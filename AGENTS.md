# AGENTS.md

This file provides guidance to LLMs when working with code in this repository.

## Project Overview

Clubhouse 3 is a Ruby on Rails 8.1 volunteer coordination application for the Black Rock Rangers volunteer organization.
Ruby 4.0 is the language target.

It replaces Clubhouse 2, a Laravel/PHP API with an EmberJS client. Clubhouse 2 is a historical reference only and is
not to be consulted (see Code Standards > Clubhouse 2).

## Tech Stack

- ruby 4.0, Rails 8.1
- MariaDB 12.3 (singular table names, not plural)
- Stimulus.js + Turbo Frames/Streams (Hotwire)
- Tailwind CSS 4 + SASS
- DaisyUI 5 component library (check class names against the installed `node_modules/daisyui`; the `daisyui-blueprint` MCP tools, when the session has them, are a second opinion)
- FontAwesome v7.1 free icons

## Development Commands

```bash
# Start development server (runs Rails + Tailwind watcher via foreman)
bin/dev

# Run all tests
bin/rails test

# Run a single test file
bin/rails test test/models/person_test.rb

# Run a specific test by line number
bin/rails test test/models/person_test.rb:42

# System tests (headless Chrome); CI runs them in their own job with 4 workers
bin/rails test:system

# Fresh checkout or worktree: npm install once (daisyUI is a Tailwind plugin in node_modules). The full suite and
# test:system build the CSS through test:prepare; a single-file test run or a server does not, so build it first
# tmp/ is gitignored: the launch.json servers that write tmp/pids/*.pid die on boot without the directory
npm install && bin/rails tailwindcss:build && mkdir -p tmp/pids

# Lint with RuboCop
bin/rubocop

# CSS duplication / palette ratchet (see Styles > CSS Rules)
ruby bin/css_lint.rb            # warn only
ruby bin/css_lint.rb --strict   # non-zero exit on any regression

# Security scan
bin/brakeman

# Importmap audit (the fourth CI lint gate)
bin/importmap audit

# Rails console
bin/rails console

# Database migrations
bin/rails db:migrate
```

## Development Environment

- Dev database: `rangers` on 127.0.0.1, credentials in `config/database.yml`, no env file needed. It holds
  real member data: its rows are read-only for agents (migrations are expected); exercise write paths in the test DB
- Sign in without a password: `GET /sign-in-as?callsign=<Callsign>` (development only; the landing page's
  "Development: Sign-In As" field submits the same request). Never set or change a password on a dev account
- The dev server runs Solid Queue inside Puma (`config/puma.rb`, `plugin :solid_queue`), so it performs
  queued jobs, mail included. Development mail goes to an SMTP sink on localhost:1025 and nothing leaves the
  machine; with no sink running the mail jobs fail. Leave failed dev jobs alone, and keep ad-hoc servers short
- A database restored from AWS says every uploaded file is on S3 (`active_storage_blobs.service_name = "amazon"`),
  so photos do not load. `bin/rails storage:localize` (`BlobLocalizer`) copies each file a row names to
  `storage/` through the AWS SDK and points its row at the disk. It reads production's bucket (`ranger-photos`;
  `RANGER_CLUBHOUSE_S3_BUCKET` names another) with the SDK's own sign-in, so run `aws login` first; it sets no
  variable and needs the sign-in only for files not already there. The database is shared and `storage/` is per
  checkout, so run it in each checkout that shows photos: rows already pointed at the disk are checked again
  and their files fetched where missing. It writes rows, so on the dev database it is the user's to run.
  Nothing moves a row back: a moved row keeps its old service in `metadata["localized_from"]`, and S3 is only
  read. Never export `RANGER_CLUBHOUSE_S3_BUCKET` for a dev server: purging a cloned row that still says
  `amazon` would then ask S3 to delete production's file
- Development logs to STDOUT: there is no `log/development.log` to tail
- Browser preview servers are in `.claude/launch.json`: `clubhouse3` (:3010), `clubhouse3-alt` (:3210 or the
  next free port), `clubhouse3-sf-mock` (:3211, `SF_MOCK_DATA=1`)
- Never `source` an `env*.sh` at the repo root: they hold live credentials, and are gitignored for that reason
- Ruby is pinned in `mise.toml`. A non-interactive shell may not activate it: if `ruby -v` differs from the
  pin, run app commands as `mise exec -- bin/rails ...`
- `port/` and `.scratch/` are untracked: they exist only in the main checkout, never in a worktree. `port/` holds
  Clubhouse 2 files and is not to be read (Code Standards > Clubhouse 2)

## Architecture

Look a feature up in `docs/FEATURES.md` before exploring the code. For every page, it lists the route, controller, owning class, tables and tests, plus traps checked against the code. When you move a route, owner or test, update its entry in the same commit.

You are the owner and long-term maintainer of this codebase, and its design is up to you.

### Route Structure
- Root redirects to login (`sessions#new`)
- Main user routes are namespaced under `/me` (dashboard, profile, schedule, timesheet, tickets, vehicles, messages)
- Person Management routes at `/person/:id`

### Key Directories
- `app/lib/` - Business logic modules (dashboard tasks, scheduling, ticketing, reports)
- `app/forms/` - Form objects for complex form handling
- `app/helpers/ui_components/` - Custom UI component helpers (hero_panel, ui_section, ui_card, etc.)
- `app/javascript/controllers/` - Stimulus controllers
- `app/presenters/` - Presenter objects
- `app/services/` - Alerts and autocomplete services; `app/validators/` - custom validators
- `ai/skills/` - The project skills (`.claude/skills` is a symlink to it); edit them there

`docs/codebase-map.md` has "where to change X" recipes; `docs/MENUS.md` documents the menu system.

### Authentication & Authorization
- `ApplicationController` includes `Authentication` concern
- Uses `Current` for request-scoped state (person, session, year, roles)
- Role-based authorization via `RoleManager` and `has_role?`
- Status-based gatekeeper for access control

### UI Component System
The app has extensive custom view helpers in `app/helpers/`:
- `hero_panel` - Page headers: title, one-sentence description, back link, year selector, progress bar (stats only with an approved plan — see `design-rules`)
- `ui_section` - Content sections with titles, badges, icons
- `ui_card` - Card containers
- `ui_form` - Forms built with `AppFormBuilder` (the builder and `form_row` live in `app/helpers/form_helper.rb`)

See `docs/UI-COMPONENTS.md` for complete API reference and `docs/DESIGN-GUIDE.md` for design system.

## Code Standards

### Ruby/Rails
- Use double-quoted strings
- Use ActiveRecord instead of raw SQL
- Use shorthand hash syntax / keyword punning (e.g., instead of func(name: name) use func(name:) )
- ActiveRecord joins/where instead of raw SQL joins
- Singular database table names (not plural)
- A new table is `utf8mb4` / `utf8mb4_unicode_ci` without its migration saying so: `create_table` names the pair
  (`config/initializers/active_record_extensions.rb`), because the databases do not share a default and the one
  the servers' tables took was latin1. `test/lib/table_charset_test.rb` fails for a table in any other collation
  (`radio_log`, `utf8mb4_general_ci`, is the one it lets through); a table is converted, never added to its list
- Confirm with user before installing new gems or packages
- Start new `.rb` files with `# frozen_string_literal: true` and a blank line (nearly every file has it; the gap is pre-convention core files)
- Strong params: Rails 8 `params.expect(x: [...])` for a form's scope, `params.expect(:x)` for one required value — no `require`/`required` call remains. A nested list of hashes needs `[[...]]` (single brackets silently drop its rows), and `expect` answers 400 when nothing permitted is left
- Optional scopes (`filter[...]`) read through `ApplicationController#scoped_params`, which returns `{}` for a bare value (`?filter=x`) instead of raising. Never on a form where an empty list clears data — use `expect` there

### Time
- `config.time_zone` is America/Phoenix with `active_record.default_timezone = :local`: datetimes are stored
  as the process's wall clock. CI, docker-compose and the ECS task definitions set `TZ=America/Phoenix`; a dev
  laptop usually does not, so code must not depend on the two agreeing
- Year windows go through `where_year` / `where_years` (`config/initializers/active_record_extensions.rb`,
  on relations: `Model.all.where_year`, not `Model.where_year`), never a `Time.zone.local(year)` range, which
  lands in the wrong hour on any machine not on Phoenix time (an hour early on a Pacific laptop)

### Linting Gaps
`bin/rubocop` enforces **layout only** — `.rubocop.yml` disables every department and re-enables ~30 `Layout/*` cops (plus three `Lint/*`) by hand. String quoting, hash syntax, and `frozen_string_literal` are **not machine-checked**; match them by hand.

- `.erb` is excluded from RuboCop — never pass `.erb` paths as explicit CLI args, RuboCop lints explicit args past `Exclude` and dies parsing ERB tags. The `herb` gem is the only ERB parser: `bundle exec herb analyze app/views` parses every template, and nothing in CI runs it (`herb actionview check` needs a `.herb.yml` with `framework: actionview`)
- `standard` is in the Gemfile but unused — no `.standard.yml`, and `bin/rubocop` runs RuboCop

### Clubhouse 2 (Historical Reference Only)
- Clubhouse 2 (`burningmantech/ranger-clubhouse-api`, Laravel/PHP, and `ranger-clubhouse-web`, EmberJS) is the
  retired application this one replaced. It is a historical reference only: do not consult it. Do not read, search
  or list its checkout (`../clubhouse2/` beside the main checkout) or the copies of its files in `port/`, and do not
  port from it
- Behavior comes from the request in hand and from this repository: its code, its tests and `docs/FEATURES.md`.
  When those do not settle a question, ask
- A comment or a `docs/FEATURES.md` trap that says what Clubhouse 2, "upstream", Laravel or Ember did records
  history. Read it where it stands; it is not a pointer to follow. The `docs/*-translation.md` files are records of
  finished translations
- Never update it: no edits, branches, commits, migrations or test runs. It does not run against this app's
  database schema

### Testing
- Tests use fixtures from `test/fixtures/*.yml`
- Support files loaded from `test/support/**/*.rb`
- Tests run in 8 worker processes, each on its own database (`clubhouse3_test_<n>`) and storage root
  (`tmp/storage-<n>`); `PARALLEL_WORKERS=1` runs serially. Anything a test writes outside the database
  at a fixed name needs the same per-worker split (`parallelize_setup` in `test/test_helper.rb`).
  A run of under 50 tests stays in one process on `clubhouse3_test`
- Worktrees share those databases: run one `bin/rails test` at a time on this machine
- Cache stores differ by env: test uses `null_store` (cache code silently no-ops in tests), dev uses `memory_store`, prod uses `redis_cache_store` (a Redis beside Puma: compose's `redis` service, or `redis-server` inside the AWS image under `bin/docker-server`; 128 MB, LRU, and `Rails.cache.clear` flushes it whole)

### Staging and Production on AWS
- Staging, production and training run on ECS in the `rangers` cluster and are deployed only by the workflows in
  `.github/workflows/`: a merge to `main` rolls staging, and `deploy.yml` promotes staging's image to production
  when an allow-listed person runs it, then rolls training on the same image (its `migrate` container rebuilds a
  redacted copy of production's database: README, "Training database"). Never dispatch, re-run or cancel those
  workflows
- The script of the "Add the migrate container" step appears three times across the two workflows and must stay
  identical: `test/lib/deploy_workflows_test.rb` runs it and checks how each use is wired. Change every copy together
- Never change the AWS services, task definitions or databases from a session: the task definition in AWS holds the environment, and a deploy swaps only the image and rebuilds the `migrate` container from the web container.
  Read-only `aws` inventory is fine

## Skills Reference

Invoke the appropriate skill(s) BEFORE starting work.

### Task → Skill Mapping

| Task Type | Invoke Skills |
|---|---|
| Any coding or planning task | `project-standards` |
| Frontend/view work | See [Frontend Change Protocol](#critical-frontend-change-protocol) below |
| Creating new pages or layouts | `design-layouts` + `design-components` + `design-rules` + `design-foundations` |
| Menu/navigation changes | `menus` |
| Code review & simplification before commit | `rails-reviewer` |
| Visual verification of UI | `project-standards` + `design-foundations` |
| Design critique, audit or polish | `impeccable` (`DESIGN.md` and `design-*` always outrank `impeccable`'s generic `craft-floor.md` defaults) |

## CRITICAL: Frontend Change Protocol

Before writing or modifying ANY file matching these paths, you MUST invoke the corresponding design skill(s) FIRST. 

Before changing anything, list every file you'll need and read them in one pass. Then make all edits, 
then run the tests once. This is a blocking requirement — do not skip it for "small" changes.

### Skill Dispatch Rules (mandatory)

| File Pattern | MUST Invoke Skills |
|---|---|
| `app/views/**` | `design-components` + `design-content` + `design-foundations` + `design-rules` (plus `design-forms` when editing forms, and `design-layouts` when changing page structure) |
| `app/assets/stylesheets/**` | `design-foundations` + `design-rules` |
| `app/helpers/**/*_helper.rb` | `design-components` + `design-forms` |
| `app/javascript/controllers/` (UI-facing) | `design-foundations` (for tokens/classes) |
| `app/models/**`, `app/forms/**` (validation messages or labels) | `design-content` (full-sentence field-naming error messages, terminology, Title Case labels) |
| Creating any new UI pattern or component | `design-rules` (approval required before implementing) |
| Any new user-facing text, labels, or messages | `design-content` (terminology + accessibility check) |
| `app/views/layouts/**` or new page templates | `design-layouts` + `design-components` + `design-rules` + `design-foundations` |
| `app/lib/menus.rb`, `app/lib/*menu*.rb` or sidebar/navbar items | `menus` |

## Styles

- **Main stylesheet / Tailwind entry point:** `app/assets/tailwind/application.css`
  — Tailwind directives, `@theme` / design tokens, and global CSS custom properties live here. Check this file first for any `--custom-property` definitions.
- **Base element styles:** `app/assets/stylesheets/base.css`
  — the `link` utility, base rules for `turbo-frame`, `main`, `kbd`, `p`, `a` and `button`, and the site-wide `--tw-ring-offset-color`.
- **Component styles:** `app/assets/stylesheets/components/`
  — One file per component (e.g., `card.css`, `navbar.css`). Look here for component-scoped selectors and custom properties.
- **Login screen:** `app/assets/stylesheets/login.css`
  — All styling specific to the login/sign-in screen. Do not put login styles anywhere else.
- **Accessibility / ADHD audience:** `app/assets/stylesheets/accessibility.css`
- **Fonts:** `app/assets/stylesheets/fonts.css`
- **Print paper:** `app/assets/stylesheets/print-page.css`
  — linked by `layouts/print` only, never imported into the Tailwind bundle.

### Conventions
- When searching for a CSS custom property or selector, search the locations above only — ignore `app/assets/builds/` (compiled output), `app/assets/stylesheets/vanilla-calendar-pro.css` (third party component), `app/assets/stylesheets/lexxy-{variables,content,editor}.css` (the vendored editor, copied from the Lexxy gem: re-theme it in `components/lexxy.css`, never in place), `app/assets/stylesheets/introjs.css` (vendored intro.js: re-theme it in `components/introjs.css`), `app/assets/stylesheets/fontawesome-subset.css` (generated by `bin/rails fontawesome:subset`)
- New component styles go in `app/assets/stylesheets/components/<component>.css`, one component per file.
  Import it from `app/assets/stylesheets/components.css` (or `utilities.css`): a file in neither index never ships.
- Prefer Tailwind utilities in markup; only add custom CSS when utilities can't express it after receiving approval first.

### Hard Rules

- No raw Tailwind color classes (`text-gray-700`, `bg-white`, `dark:bg-gray-800`, etc.) — use DaisyUI semantic colors (`text-base-content`, `bg-base-100`, `text-primary`, etc.) or bridge tokens (`text-body`, `bg-primary`)
- New UI components need the user's explicit approval first (`design-rules`)
- New color styling needs the user's explicit approval first (`design-rules`)
- Buttons come from `ButtonHelper` methods, not raw `<button>` HTML
- Forms use `AppFormBuilder` / `ui_form`, not raw `form_with` without the builder
- Every user-facing element works in dark mode
- Interactive elements have a 36px minimum touch target (see `design-foundations`)

### CSS Rules

Full ladder and rationale: `docs/css-dry-rules.md`. `/css:census` regenerates the report;
`ruby bin/css_lint.rb --strict` is the ratchet, with the ceiling in `.css-baseline.json`. It
measures **`app/views` and `app/helpers`** -- the two places this app keeps class strings -- and
the rules it counts by (palette colour, arbitrary value, `!important`, class-shaped string) live in
`lib/css_matchers.rb`, tested by `test/lib/css_census_matchers_test.rb`. One rule reaches
`app/javascript` too, and fails in any mode: a class name glued to a `${}` placeholder.

The lint reads source, so it misses a class written where its patterns do not look: a lone token
in a hash, a string with a quote in it. `test/lib/compiled_stylesheet_test.rb` asks the build
instead. Every palette colour, arbitrary value and `!important` that Tailwind compiled into a
utility class is on a list there by name, with the reason it is allowed or a note that none is on
record. Adding one means adding its line; removing the last use of one means deleting its line.
Three limits, spelled out in the test's header: a class named in an ERB, HTML or JavaScript comment
counts as a use, because Tailwind reads those as text (it skips Ruby `#` comments); a value inside
`@apply` or an `!important` declaration in a stylesheet is not a class, so stylesheets are outside
the lists; and Ruby that only spells a class with an important (`rows.filter!`, `if !hidden`) is
left out of the build in `application.css` rather than listed (the `@source` paragraph below).

The same test fails on a class the app writes that has no rule in the build: a misspelling, or a daisyUI 4 name.
A class that is only a hook for a script or a test goes on its `UNSTYLED` list with the reason. It does not see a
misspelled class alone in a bare string (`"py-3x"` in a hash) or in a `classList` call.

`docs/css-refactor/` is the record of the refactor that set those ceilings — unit by unit, with
what each measured and what was deliberately left alone. Read `plan.md` before assuming a rule is
stale: several look like dead weight and are load-bearing, and it says which. Two things it
documents are easy to relearn the hard way — **`@utility` cannot be nested**, so a file declaring
one cannot be wrapped in `@layer` or imported with `layer()`; and **`bin/css_check` cannot see a
CSS-only change**, because no markup moves and every snapshot matches. `bin/css_cascade.js` is
the instrument for that second gap.

- **Check for a daisyUI component class before writing utilities.** A hand-rolled
  `inline-flex items-center justify-center rounded-md px-4 py-2` is a `btn`. Check the class
  exists in daisyUI 5 — v4 names like `card-bordered` silently do nothing.
- **Semantic tokens only in views.** No `bg-white`, `text-gray-*`, `bg-blue-*`. The palette
  colours that survive are listed, each with its reason, in
  `test/lib/compiled_stylesheet_test.rb`: the two crop neutrals (`profile_photos/crop.html.erb`)
  and the progress badge's gradient (`UiProgressBoxHelper`).
- **Never build a class name by interpolation.** `"icon-#{color}"` and `"bg-#{c}-500"` are
  invisible to the scanner and compile to nothing. Use a frozen lookup hash with `fetch`.
  Gluing counts: in JS, `` `chip${…}` `` hides `chip` itself, so write each name whole.
- **Extract on the third occurrence**, not the second: a partial with strict locals, a helper,
  or an `@utility`. Two similar strings are usually a coincidence.
- **No inline `style=`, arbitrary values (`p-[13px]`), or `!important` without a written
  reason.** A genuinely dynamic number goes through a CSS custom property.

Class strings only compile where Tailwind scans: the `@source` list in
`app/assets/tailwind/application.css`, with automatic detection off (`source(none)`). That is
`app/views`, `app/helpers`, `app/javascript`, `app/lib` and `config`. Not `app/models`,
`app/presenters`, `app/controllers` or `app/services`, and never a `.css` file (`@apply` still
works there). A new home for class strings needs its own `@source` line. One file inside the
list is left out with `@source not`: the vendored Lexxy bundle (`app/javascript/vendor/lexxy-*.js`),
whose ordinary words compile into daisyUI classes no page uses. Two tokens are left out by name
with `@source not inline(...)`: `select!` and `!modal`, Ruby (a bang method, a negation) that the
scanner read as daisyUI classes with an important.

### Design Documentation Reference

`DESIGN.md` at the repo root holds the design system's named rules and tokens, and `PRODUCT.md` the audience and
tone; the `impeccable` skill reads both.

After invoking skills, consult these docs for detailed API signatures:
1. `docs/DESIGN-GUIDE.md` - Complete design system (colors, typography, components)
2. `docs/UI-COMPONENTS.md` - Helper method signatures and usage examples
3. `docs/form_helper.md` - Form builder API reference

## Agent skills

### Issue tracker

Issues and PRDs live as local markdown under `.scratch/<feature-slug>/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context — `CONTEXT.md` at the repo root; ADRs go in `docs/adr/` (created with first ADR). See `docs/agents/domain.md`.

## For planning agents

When planning new features or architectural changes:
- Look up existing routes, owners, tables, tests, and traps in `docs/FEATURES.md` and domain terms in `CONTEXT.md`.
- Invoke `project-standards` to place work across Clubhouse 3's layers (`app/controllers/`, `app/forms/`, `app/lib/`, `app/models/`, `app/presenters/`, `app/helpers/`, `app/services/`, `app/jobs/`).
- Invoke the matching `design-*` and `menus` skills above before designing any UI, form, or navigation change (`design-rules` requires explicit user approval before introducing new UI components or color treatments).
- Use `rails-reviewer` after implementation to verify layer placement, conventions, and simplification before committing.