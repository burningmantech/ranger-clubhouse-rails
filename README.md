# Clubhouse 3

The Black Rock Rangers' volunteer coordination application: Ruby 4.0, Rails 8.1, MariaDB 12.3,
Hotwire, Tailwind CSS 4 and daisyUI 5. It replaces Clubhouse 2 (`ranger-clubhouse-api` and
`ranger-clubhouse-web`).

## Development

```bash
bin/setup        # gems and database, then starts bin/dev (--skip-server to stop short)
bin/dev          # Rails on :3000 plus the Tailwind watcher
bin/rails test   # the suite; bin/rails test:all adds the system tests (headless Chrome)
bin/rubocop && bin/brakeman && ruby bin/css_lint.rb --strict && bin/importmap audit
```

Development signs in without a password through `GET /sign-in-as`. `AGENTS.md` holds the
conventions, and `docs/FEATURES.md` maps every page to its route, owner, tables and tests.

## Deployment

Clubhouse 3 runs on AWS ECS Fargate in the `rangers` cluster, like the rest of the Ranger
services, as `ranger-clubhouse-rails-staging-fg`, `ranger-clubhouse-rails-production-fg` and
`ranger-clubhouse-rails-training-fg`. It takes over Clubhouse 2's hostnames; nothing changes in DNS.

Deploys happen only through GitHub Actions (`.github/workflows/`):

1. **Every pull request** runs Lint, Tests, System tests and Build Docker image. `main` takes nothing
   but a pull request with those four checks green, with no bypass.
2. **A merge to `main`** runs them again, pushes the image to ECR as `:<sha>`, rolls the staging service
   to it by digest (`deploy-staging` in `cicd.yml`) and, once the roll is stable, points `:staging` at it.
   Check your change at the staging hostname.
3. **Deploy to production** is a workflow you run by hand from the Actions tab (`deploy.yml`). It
   reads the image and commit from the staging service's task definition, so it promotes exactly
   what staging runs, by digest, and rolls the production service, then the training service
   ([Training database](#training-database)). Only the accounts in its `DEPLOYERS` list at the top
   of the file may run it. A re-run is refused, because it would read staging again and could
   release a different commit: start a new run instead.

Staging and production migrate the database inside the new task definition: a `migrate` container runs
`bin/rails deploy:migrate` and the web container starts only once it exits cleanly. That happens on every
task launch, so with nothing pending it is a short boot and exit. A failed migration stops each new
task before it serves; after three, the service rolls back and the deploy fails. The old tasks serve
throughout, so a migration must still work beside the release before it: rename a table or column
over two deploys, never one. The migration's output is the `ecs/migrate/<task id>` stream in the
service's log group. Training's `migrate` container rebuilds its database instead, and training is
offline while it does ([Training database](#training-database)).

`deploy:migrate` is `db:migrate` with three guards (`lib/deploy_migration_guard.rb`). MariaDB keeps
whatever part of a failed migration ran, so a migration that started and never finished is not run
again by the relaunches. A statement waits 30 seconds at most for a table lock, since an `ALTER`
waiting behind an open transaction holds up every query on that table. A second runner waits for the
first instead of failing. After a failed migration, repair the database by hand, delete the marker,
then deploy again (re-run the failed job for staging; start a new run for production):

```sql
DELETE FROM ar_internal_metadata WHERE `key` = 'deploy_migration_started';
```

**Restoring a database** on AWS, the Clubhouse 2 cutover included, starts with the service's desired
count at 0, because any task launch migrates. Follow the order in `docker-compose.yml`, run its
migration step as a one-off task with the command `bin/rails deploy:migrate`, and scale the service
back up only once `BroadcastMailSandbox` is back on.

The image runs nginx in front of Puma (`docker/nginx/`, started together by `bin/docker-server`): it
refuses probes and overwrites the forwarded headers before Rails sees a request, and
`docker/nginx/check.sh`, which CI runs inside the built image, proves each rule.

The task definitions live in AWS and hold the environment; a deploy changes only the image and
rebuilds the `migrate` container from the web container, so **rolling back** is pointing the service
at the previous task-definition revision:

```bash
aws ecs update-service --cluster rangers --service ranger-clubhouse-rails-production-fg --task-definition ranger-clubhouse-rails-production-fg:<N>
```

That is not enough when the release being rolled back changed stored values the older one reads,
as `20261227000001_rename_work_access_pass_to_sap` does. The same is true when the circuit breaker
rolled the service back by itself after the migration had run. The older image has no `down` for
that migration, so:

1. Run the `down` from the newer task-definition revision, as a one-off task whose web container's
   command is `bin/rails db:migrate:down VERSION=20261227000001`.
2. Point the service at the older revision with the command above plus `--force-new-deployment`,
   so every task starts fresh and none keeps a setting it read as unset.
3. Before deploying the newer release again, delete the `deploy_migration_started` marker (the
   statement above): it still names this migration, and the guard would refuse to run it.

Production promotes whatever staging's completed deployment runs, so rolling staging back also
changes what the next production deploy ships. Training goes back cleanly to one revision only, the
one whose dump its database held before the latest build (usually the revision before): a build
keeps that dump, and that revision loads it again. Any other revision has to build again, and its
build refuses when production has run a migration that image does not have.

Each service's database is reachable only from inside the VPC: run a one-off task in the cluster
and port-forward through Session Manager. The beta at `clubhouse3.dev` and the deployment under
`deploy/aws/` are separate from all of this and are deployed by hand.

### Training database

A training server is a Groundhog Day server (`RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME` set) labelled
`RANGER_CLUBHOUSE_ENVIRONMENT=Training`. Its database is a redacted copy of the database named by
`RANGER_DB_CLONE_FROM_*`, wound back to that moment (`TrainingDatabase`, `app/lib/training_database.rb`).

The redaction (`RedactDatabase`, whose header lists what it removes and keeps) replaces every password,
so a member's own password does not work on training: only the practice accounts sign in, with
`RANGER_CLUBHOUSE_HQ_TRAINING_PASSWORD`. Addresses, phone numbers, email addresses, notes and reasons
written about people, and messages go; legal names, gender identity and pronouns stay.

The label `RANGER_CLUBHOUSE_ENVIRONMENT` must be spelled exactly (`Production`, `Staging`, `Training`).
A `RAILS_ENV=production` server labelled anything else, or not at all, is held like staging: its mail, broadcast
mail and texts reach no member (only a configured test inbox) and it refuses Salesforce and Moodle writes (`Current.held_like_staging?`).

- `bin/rails deploy:training_db` is what its `migrate` container runs in place of `deploy:migrate`. It does
  nothing when the database was already built for this deploy (`TASK_UPDATED`), loads this deploy's dump when
  S3 already has it, and otherwise copies the clone source to the task's disk, loads it into the training
  database itself, redacts it there and saves it to `training/dumps/<TASK_UPDATED>.sql.gz`. No other
  database is used, and the server's login needs no rights outside its own.
- Before it replaces the tables, a build or a deploy's load waits up to ten minutes for every other
  connection to the training database to close, and refuses, listing them, if one stays: ECS reports a
  task stopped minutes before its server's process ends.
- Between a build's first drop and the end of its redaction the training database holds what production
  holds. A build that fails in between empties it again. So does one that ECS stops, as long as the
  emptying ends within the 30 seconds a stopped task is given. A build killed before that leaves the
  rows and no marker, and a launch that finds no marker empties the database before it does anything
  else, without waiting for other connections.
- At 04:00 the server reloads that dump, which throws away the day's changes.
- Neither the build nor the reload drops a `solid_*` table, the queue's and the cable's, which the server
  cannot start without. The build creates the ones training lacks, shaped as production's, and empties
  them all. One that is already there keeps its shape, so a migration that alters a `solid_*` table has to
  be applied to the training database by hand before that release is deployed. Until it is, the build
  refuses before it copies anything and names the tables whose columns are not production's.
- The copy still names production's stored files, the photos among them. A training server drops its
  record of such a file and never deletes the file: it deletes only under `training/`, where everything
  it stores itself goes (`TrainingStorageGuard`, `config/initializers/training_storage_guard.rb`).
- By hand, on a development machine: `bin/rails clubhouse:create_training_db CONFIRM=<database>` builds from
  the clone source in a working database beside its own, `<database>_build`, replaces its own with the
  finished result and leaves the dump in `tmp/`; `bin/rails clubhouse:reload_training_db CONFIRM=<database>`
  loads it again.

Deploy to production rolls training after production, on the same image. The build copies its clone
source, production's database, and never migrates, so it relies on production having migrated first:
training is never rolled on its own. To rebuild it, start a new Deploy to production run, which also
promotes whatever staging runs then.

- The run stops training before it rolls it: it sets the count to 0, waits until ECS reports no running
  task, and only then starts the new one, because the build drops and reloads the tables a server would
  still be serving. Training is offline from that step until the new task has built its database and
  passed its health checks. A run that ends between the two steps leaves training stopped until the
  next Deploy to production.
- The service must also stop its old task before it starts a new one (minimum healthy 0%, maximum 100%,
  circuit breaker with rollback), so a task ECS starts on its own never builds beside a running server.
  The workflow refuses to roll training otherwise. A failed build is tried three times, then the service
  returns to the task definition of its last completed deployment.
- That fallback is trusted only when a server was running on a task definition a deploy made as the run
  began. Its `migrate` container runs first, and finds its database as it left it or loads its own dump
  again. In every other case, and when AWS does not answer the step that checks, the run sets
  training's count to 0 when its roll fails or outlasts the 30-minute wait. A task definition registered
  by hand has no `migrate` container, so its server starts at once on whatever the database holds, and a
  deployment that a count of 0 completed never built anything. So until one build has passed, a failed
  roll always leaves training stopped. Read the build's error in the newest `ecs/migrate/<task id>`
  stream of the service's log group, fix it, and start a new run.
- Training runs one task, and every roll sets its count to 1. Never raise the count above 1 or start
  its task definition by hand: a second task would build in the database the first is serving. The
  build's wait for other connections is the last thing in the way of that, not a reason to try it.
- A training server left at a count of 0 is started again by the next production deploy, so its
  build runs inside a deployment. Raising the count by hand is not a deployment: nothing stops a
  failing build there, it is relaunched without limit, and each attempt copies production again.
  Set the count back to 0 and let a deploy start it.
- A run keeps the one promotion slot until training is back, so the next Deploy to production waits
  for the build. When it cannot wait, cancel the earlier run once its production steps are green: it
  is only waiting, and the new run's training roll replaces the unfinished build. A migration in
  the new release that alters a table the unfinished build is copying at that moment waits its 30
  seconds and fails; repair it as above.

**Setting up a training server** is done once, by hand, in AWS and in the databases: a deploy changes
none of it. Until the last step, a Deploy to production run deploys production and then stops, red, at
"Check that training stops its old task first", with training untouched. That step goes last because
it is the switch: the first run after it starts the server and builds its database.

1. **Task role.** It reads the whole files bucket, and writes and deletes only under `training/`:
   `s3:ListBucket` on the bucket, `s3:GetObject` on every key, and `s3:PutObject`, `s3:DeleteObject`
   and `s3:AbortMultipartUpload` on `training/*`. It has no SES policy. Never give it a copy of the
   staging or production role: a training database still names production's photo files, and
   re-cropping a photo deletes the files it replaces. Under this role that delete is refused and
   leaves a failed job, which the next build clears.
2. **Databases.** The clone source needs a password login that can only read (`SELECT`, `SHOW VIEW`).
   Training's own login needs all privileges on its database and on the working database beside it,
   `<database>_build`: every task launch drops that one by name before anything else, so without the
   grant every launch fails. Its server needs room for both databases at once.
3. **Task definition.** A revision made by hand, with the web container only. What it needs that
   production's does not:
   - `RANGER_CLUBHOUSE_ENVIRONMENT=Training`, and `RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME`, the day and
     time the copy is wound back to.
   - `RANGER_DB_CLONE_FROM_HOST_NAME`, `_DATABASE_NAME`, `_USER_NAME` and `_PASSWORD`: the read-only
     login from step 2 (`_PORT` too when it is not 3306). Each deploy moves the host, user and
     password to the `migrate` container, the only one that reads the clone source, and carries them
     over from the old one on later deploys; the web container keeps `_DATABASE_NAME`, which its daily
     reload reads to refuse to wipe that database.
   - Nothing for TLS. A database host ending in `rds.amazonaws.com`, this one's and the clone
     source's, is checked against the tracked `config/rds-global-bundle.pem` (`config/database.yml`,
     `DatabaseDump.ssl_ca_for`). `RANGER_DB_SSL_CA` names another bundle, and wins, when it is set.
   - `RANGER_CLUBHOUSE_HQ_TRAINING_PASSWORD`, a password never used on production. The redaction
     replaces every password with one no one holds, so this is the only way in: without it not even the
     three practice accounts (`GroundHogDay::HQ_TRAINING_ACCOUNTS`) can sign in.
   - A `SECRET_KEY_BASE` of its own, and no `RANGER_CLUBHOUSE_SES_MAIL_LIVE`.

   Keep the execution role the other services use: a revision that names the task role there cannot
   pull the image, and every later deploy is rendered from the family's newest revision. Do not point
   the service at this revision. It has no `migrate` container, so the web container would start on a
   database nobody built; the deploy adds that container and rolls the service.
4. **Service.** Stop the old task first. With the count at 0 this starts nothing:

   ```bash
   aws ecs update-service --region us-west-2 --cluster rangers --service ranger-clubhouse-rails-training-fg --deployment-configuration 'maximumPercent=100,minimumHealthyPercent=0,deploymentCircuitBreaker={enable=true,rollback=true}'
   ```

Then start a new Deploy to production run. If the first build fails three times, the service returns
to the revision it had before, which has no `migrate` container and an empty database: set the count
to 0, fix the cause and start a new run.
