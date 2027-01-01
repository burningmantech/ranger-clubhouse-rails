# frozen_string_literal: true

require "test_helper"
require "open3"

# The deploy jobs build each task's migrate container with one step, used once in cicd.yml and twice
# in deploy.yml (.github/workflows/). These tests check how each use is wired to its render and its
# deploy, and run the steps' scripts the way Actions does, on made-up task definitions; nothing
# reaches AWS.
class DeployWorkflowsTest < ActiveSupport::TestCase
  WORKFLOWS = { "cicd.yml" => "deploy-staging", "deploy.yml" => "push-to-production" }.freeze
  RENDER_ACTION = "aws-actions/amazon-ecs-render-task-definition@"
  DEPLOY_ACTION = "aws-actions/amazon-ecs-deploy-task-definition@"
  SIGN_IN_ACTION = "aws-actions/configure-aws-credentials@"
  BASH = %w[bash --noprofile --norc -eo pipefail -c].freeze
  WEB_IMAGE = "repo@sha256:#{"a" * 64}"
  NOT_AS_EXPECTED = "The migrate container did not come out as this step's assertion expects"

  # Stands in for the AWS CLI: it answers with the files beside it, about the training service and
  # about whichever task definition it is asked for, and writes down each change it is told to make
  # and each wait. A file beside it breaks it: never-stable fails a wait, no-answers every question
  # and no-changes every change.
  FAKE_AWS = <<~'SH'
    #!/bin/sh
    here=$(dirname "$0")
    case "$*" in *"ecs describe-"*) test ! -e "$here/no-answers" || exit 255 ;; esac
    case "$*" in
      *"ecs update-service"*) test ! -e "$here/no-changes" || exit 255; echo "$*" >> "$here/updates"; echo '{"service": {"desiredCount": 0}}' ;;
      *"ecs describe-task-definition"*) cat "$here/task-definition.json" ;;
      *"ecs wait services-stable"*) echo "$*" >> "$here/waits"; test ! -e "$here/never-stable" || exit 255 ;;
      *"--services app-training-fg"*) cat "$here/answer.json" ;;
      *) echo '{"services": []}' ;;
    esac
  SH
  TRAINING_REVISION = "arn:aws:ecs:us-west-2:123456789012:task-definition/app-training-fg:2"
  STOP_TRAINING = "ecs update-service --cluster cluster --service app-training-fg --desired-count 0 --output json"

  test "every use of the step reads its own render and feeds its own deploy" do
    services = WORKFLOWS.keys.index_with do |file|
      steps = steps_of(file)
      ids = steps.filter_map { _1["id"] }

      assert_equal ids.uniq, ids, file
      steps.each_index.select { steps[_1]["run"] == step_script }.map do |at|
        render, step, deploy = steps.values_at(at - 1, at, at + 1)
        # Only training has a step before its roll: the one that stops its server.
        deploy = steps[at + 2] if deploy.to_h["name"] == "Stop the training server"

        assert action?(render, RENDER_ACTION), file
        assert action?(deploy, DEPLOY_ACTION), file
        assert_equal "${{ steps.#{render["id"]}.outputs.task-definition }}", step.dig("env", "RENDERED"), file
        assert_equal "${{ steps.#{step["id"]}.outputs.task-definition }}", deploy.dig("with", "task-definition"), file
        assert_equal render.dig("with", "task-definition-family"), deploy.dig("with", "service"), file
        deploy.dig("with", "service")
      end
    end

    assert_equal ["${{ env.AWS_ECS_SERVICE }}"], services["cicd.yml"]
    assert_equal ["${{ env.AWS_ECS_SERVICE }}", "${{ env.AWS_ECS_TRAINING_SERVICE }}"], services["deploy.yml"]
    # The step picks its command by how the family's name ends.
    assert_equal "${{ vars.PROJECT_ID }}-staging-fg", workflow("cicd.yml").dig("env", "AWS_ECS_SERVICE")
    assert_equal "${{ vars.PROJECT_ID }}-production-fg", workflow("deploy.yml").dig("env", "AWS_ECS_SERVICE")
    assert_equal "${{ vars.PROJECT_ID }}-training-fg", workflow("deploy.yml").dig("env", "AWS_ECS_TRAINING_SERVICE")
  end

  # The training build is skipped when TASK_UPDATED has not changed, so a line lost from this copy
  # would leave training on old data with every run green.
  test "the training render passes what production's does, to its own family" do
    renders = steps_of("deploy.yml").select { action?(_1, RENDER_ACTION) }.map { _1["with"] }

    assert_equal 2, renders.size
    production, training = renders.map { _1.except("task-definition-family") }
    assert_equal production, training
    assert_includes training["environment-variables"].lines(chomp: true), "TASK_UPDATED=${{ steps.date.outputs.date }}"
  end

  test "adds a migrate container that the web container waits on" do
    definition = task_definition
    result = run_step(definition)
    web, migrate = containers(result).values_at("web", "migrate")

    assert_equal [{ "containerName" => "migrate", "condition" => "SUCCESS" }], web["dependsOn"]
    assert_equal false, migrate["essential"]
    assert_equal %w[bin/rails deploy:migrate], migrate["command"]
    assert_equal WEB_IMAGE, migrate["image"]
    assert_equal web["environment"], migrate["environment"]
    assert_equal web["logConfiguration"], migrate["logConfiguration"]
    assert_nil migrate["portMappings"]
    assert_nil migrate["dependsOn"]
    assert_equal definition.except("containerDefinitions"), result.except("containerDefinitions")
  end

  # Only the build reads the clone source. The web container keeps the source's name, which its
  # daily reload reads to refuse to wipe that database.
  test "the clone source's login goes to the migrate container alone, and stays there on a later roll" do
    login = %w[RANGER_DB_CLONE_FROM_HOST_NAME RANGER_DB_CLONE_FROM_USER_NAME].map { { "name" => _1, "value" => "x" } }
    name = { "name" => "RANGER_DB_CLONE_FROM_DATABASE_NAME", "value" => "rangers" }
    password = { "name" => "RANGER_DB_CLONE_FROM_PASSWORD", "valueFrom" => "arn:aws:ssm:us-west-2:123456789012:parameter/p" }
    definition = task_definition.merge("family" => "app-training-fg")
    web = definition["containerDefinitions"].first
    web["environment"] += [login.first, name, login.last]
    web["secrets"] = [password]
    result = run_step(definition)
    web, migrate = containers(result).values_at("web", "migrate")

    assert_equal [{ "name" => "RAILS_ENV", "value" => "production" }, name], web["environment"]
    assert_empty web["secrets"]
    assert_equal web["environment"] + login, migrate["environment"]
    assert_equal [password], migrate["secrets"]
    # The next render is of the revision this one registered: its web container has no login.
    assert_equal result, run_step(result)
    # A web container that names a login again, in a revision made by hand, is the one used.
    result["containerDefinitions"].first["environment"] << { "name" => "RANGER_DB_CLONE_FROM_USER_NAME", "value" => "y" }
    assert_equal "y", containers(run_step(result))["migrate"]["environment"].find { _1["name"].end_with?("USER_NAME") }["value"]
  end

  test "the task definition's family picks the migrate container's command" do
    commands = { "app-staging-fg" => "deploy:migrate", "app-production-fg" => "deploy:migrate", "app-training-fg" => "deploy:training_db" }

    commands.each do |family, task|
      migrate = containers(run_step(task_definition(family)))["migrate"]

      assert_equal ["bin/rails", task], migrate["command"], family
    end
  end

  # A training revision registered by hand with the web container alone has no login to move, and
  # the build would fail on every run after training was stopped.
  test "stops a training deploy whose migrate container lacks the clone source's login" do
    definition = task_definition("app-training-fg")
    web = definition["containerDefinitions"].first
    web["environment"].reject! { _1["name"].end_with?("HOST_NAME") }
    web["environment"].find { _1["name"].end_with?("USER_NAME") }["value"] = ""
    web["secrets"] = []
    bare = step_failure(definition)
    web_only = step_failure(task_definition.merge("family" => "app-training-fg"))

    assert_includes bare, "does not set RANGER_DB_CLONE_FROM_HOST_NAME, RANGER_DB_CLONE_FROM_USER_NAME, RANGER_DB_CLONE_FROM_PASSWORD,"
    assert_includes web_only, "does not set RANGER_DB_CLONE_FROM_HOST_NAME, RANGER_DB_CLONE_FROM_DATABASE_NAME, " \
                              "RANGER_DB_CLONE_FROM_USER_NAME, RANGER_DB_CLONE_FROM_PASSWORD,"
    assert_not_includes bare, "rangers"
  end

  # The step cannot see inside an environment file, so it cannot say where a login in one ends up.
  test "stops a training deploy whose web container reads environmentFiles, and only training's" do
    files = [{ "value" => "arn:aws:s3:::bucket/web.env", "type" => "s3" }]
    training = task_definition("app-training-fg")
    training["containerDefinitions"].first["environmentFiles"] = files

    assert_includes step_failure(training), "The training web container reads environmentFiles"
    %w[app-staging-fg app-production-fg].each do |family|
      definition = task_definition(family)
      definition["containerDefinitions"].first["environmentFiles"] = files

      assert_equal files, containers(run_step(definition))["web"]["environmentFiles"], family
    end
  end

  test "stops the deploy for a family it has no command for" do
    unknown = step_failure(task_definition.merge("family" => "app-beta-fg"))
    missing = step_failure(task_definition.except("family"))

    assert_includes unknown, "No migrate command is known for the task-definition family 'app-beta-fg'"
    assert_includes missing, "No migrate command is known for the task-definition family 'null'"
  end

  test "a later roll rebuilds the migrate container from the new web container" do
    rolled = run_step(task_definition)
    new_image = "repo@sha256:#{"b" * 64}"
    rolled["containerDefinitions"].find { _1["name"] == "web" }["image"] = new_image
    result = run_step(rolled)

    assert_equal new_image, containers(result)["migrate"]["image"]
    assert_equal 2, result["containerDefinitions"].size
    assert_equal result, run_step(result)
  end

  test "keeps the web container's other dependencies, and the migrate container waits for them too" do
    definition = task_definition
    router = { "containerName" => "log-router", "condition" => "START" }
    definition["containerDefinitions"] << { "name" => "log-router", "image" => "router", "essential" => true }
    definition["containerDefinitions"].first["dependsOn"] = [router]
    web, migrate = containers(run_step(definition)).values_at("web", "migrate")

    assert_equal [router, { "containerName" => "migrate", "condition" => "SUCCESS" }], web["dependsOn"]
    assert_equal [router], migrate["dependsOn"]
  end

  test "stops the deploy when the web container sets an entryPoint" do
    definition = task_definition
    definition["containerDefinitions"].first["entryPoint"] = %w[bin/docker-server]

    assert_includes step_failure(definition), NOT_AS_EXPECTED
  end

  test "stops the deploy when the task definition has no web container" do
    definition = task_definition
    definition["containerDefinitions"].first["name"] = "something-else"

    assert_includes step_failure(definition), NOT_AS_EXPECTED
  end

  # The training build is made in the database the old task would still be serving, and two tasks
  # at once would build in one database.
  test "the training roll is refused unless the service stops its old task first" do
    steps = steps_of("deploy.yml")
    at = steps.index { _1["name"] == "Check that training stops its old task first" }
    breaker = { "enable" => true, "rollback" => true }
    stop_first = { "minimumHealthyPercent" => 0, "maximumPercent" => 100, "deploymentCircuitBreaker" => breaker }
    service = ->(configuration, count: 1) { { "desiredCount" => count, "deploymentConfiguration" => configuration } }
    refused = [
      service[stop_first.merge("minimumHealthyPercent" => 100, "maximumPercent" => 200)],
      service[stop_first.merge("minimumHealthyPercent" => 50)],
      service[stop_first.merge("maximumPercent" => 200)],
      service[stop_first.except("deploymentCircuitBreaker")],
      service[stop_first.merge("deploymentCircuitBreaker" => breaker.merge("rollback" => false))],
      nil
    ]

    assert at
    assert_equal "${{ env.AWS_ECS_TRAINING_SERVICE }}", steps[at + 1].dig("with", "task-definition-family")
    # A server left at 0 is not refused: the roll is what starts it.
    [0, 1].each { |count| assert_nil refusal(steps[at]["run"], service[stop_first, count:]), "at a count of #{count}" }
    refused.each do |described|
      assert_includes refusal(steps[at]["run"], described).to_s, "must roll at minimum 0% and maximum 100%", described.inspect
    end
  end

  # Training's build needs a task to run in, and two tasks would build in one database. The other
  # two services keep the count AWS holds: a count written here would scale production to it.
  test "only training's steps set a task count: its roll to one, and the two that stop it to zero" do
    rolled = WORKFLOWS.keys.flat_map do |file|
      steps_of(file).select { action?(_1, DEPLOY_ACTION) }.map { [file, _1.dig("with", "service"), _1.dig("with", "desired-count")] }
    end
    scripted = WORKFLOWS.keys.flat_map do |file|
      steps_of(file).select { _1["run"].to_s.include?("desired-count") }
                    .map { [file, _1["name"], _1["run"].scan(/--service \S+ --desired-count \S+/)] }
    end
    stop = ['--service "${AWS_ECS_TRAINING_SERVICE}" --desired-count 0']

    assert_equal [
      ["cicd.yml", "${{ env.AWS_ECS_SERVICE }}", nil],
      ["deploy.yml", "${{ env.AWS_ECS_SERVICE }}", nil],
      ["deploy.yml", "${{ env.AWS_ECS_TRAINING_SERVICE }}", 1]
    ], rolled
    assert_equal [
      ["deploy.yml", "Stop the training server", stop],
      ["deploy.yml", "Stop a training server that nothing built a database for", stop]
    ], scripted
  end

  # The build is made in the training database itself, so every training task is stopped before
  # the roll, with nothing that can fail in between. What the step notes first is what the step
  # after a failed roll goes by: only a task definition a server is running on says that a
  # database was built for it.
  test "training is stopped directly before its roll, and what a server was running on is noted first" do
    steps = steps_of("deploy.yml")
    at = steps.index { _1["name"] == "Stop the training server" }

    assert at
    assert_equal step_script, steps[at - 1]["run"]
    assert action?(steps[at + 1], DEPLOY_ACTION)
    assert_equal "${{ env.AWS_ECS_TRAINING_SERVICE }}", steps[at + 1].dig("with", "service")

    script = steps[at]["run"]
    running = { "taskDefinition" => TRAINING_REVISION, "desiredCount" => 1, "runningCount" => 1,
                "deployments" => [{ "rolloutState" => "COMPLETED" }] }
    by_a_deploy = stopping(script, running, %w[web migrate])
    not_built = [
      stopping(script, running, %w[web]),
      # A count of 0 completes a deployment whether or not its build ever passed.
      stopping(script, running.merge("desiredCount" => 0, "runningCount" => 0), %w[web migrate]),
      stopping(script, running.merge("runningCount" => 0), %w[web migrate]),
      stopping(script, running.merge("deployments" => [{ "rolloutState" => "IN_PROGRESS" }]), %w[web migrate]),
      stopping(script, running.merge("deployments" => [{ "rolloutState" => "IN_PROGRESS" }, { "rolloutState" => "COMPLETED" }]),
               %w[web migrate])
    ]
    unsettled = stopping(script, running, %w[web migrate], broken: %w[never-stable])

    assert_equal "1", by_a_deploy[:noted]
    not_built.each { assert_equal "0", _1[:noted], _1[:output] }
    [by_a_deploy, *not_built].each do |stopped|
      assert stopped[:passed], stopped[:output]
      assert_equal [STOP_TRAINING], stopped[:updates]
      assert_equal 1, stopped[:waits]
      # A task definition holds credentials.
      assert_not_includes stopped[:output], "kept-out-of-the-log"
    end
    # The count is 0 by then and the roll will not run, and the log has already said what that means.
    assert_not unsettled[:passed]
    assert_equal [STOP_TRAINING], unsettled[:updates]
    assert_includes unsettled[:output], "it stays stopped until the next Deploy to production"
  end

  # A failed build puts the service back on the task definition of its last completed deployment,
  # at the count the roll set. That is trusted only when a server was running on a task definition
  # with a migrate container as the run began. One registered by hand starts its server on a
  # database nothing built, and a count of 0 completes a deployment whose build never passed. With
  # no answer from AWS there is nothing to trust either, and no later step to stop training.
  test "a failed training roll stops training unless what it falls back to builds its database first" do
    steps = steps_of("deploy.yml")
    at = steps.index { _1["name"] == "Stop a training server that nothing built a database for" }

    assert at
    stop, roll = steps.values_at(at - 2, at - 1)
    assert action?(roll, DEPLOY_ACTION)
    assert_equal "${{ env.AWS_ECS_TRAINING_SERVICE }}", roll.dig("with", "service")
    assert_equal "${{ failure() && steps.#{roll.fetch("id")}.outcome == 'failure' }}", steps[at]["if"]
    assert_equal "Stop the training server", stop["name"]
    assert_equal "${{ steps.#{stop.fetch("id")}.outputs.fallback-builds }}", steps[at].dig("env", "FALLBACK_BUILDS")

    script = steps[at]["run"]
    by_hand = after_a_failed_roll(script, %w[web], noted: "1")
    by_a_deploy = after_a_failed_roll(script, %w[web migrate], noted: "1")
    never_started = after_a_failed_roll(script, %w[web migrate], noted: "1", count: 0)
    never_ran = after_a_failed_roll(script, %w[web migrate], noted: "0")
    not_noted = after_a_failed_roll(script, %w[web migrate], noted: "")
    gone = after_a_failed_roll(script, nil, noted: "1")
    unanswered = after_a_failed_roll(script, %w[web migrate], noted: "1", broken: %w[no-answers])
    refused = after_a_failed_roll(script, %w[web], noted: "1", broken: %w[no-changes])

    [by_hand, never_ran, not_noted, gone, unanswered].each do |stopped|
      assert stopped[:passed], stopped[:output]
      assert_equal [STOP_TRAINING], stopped[:updates]
      assert_includes stopped[:output], "It was stopped (count 0)"
    end
    assert_includes by_hand[:output], "app-training-fg is on app-training-fg:2, which has no migrate container"
    assert_includes never_ran[:output], "no server was running on a task definition with a migrate container"
    [gone, unanswered].each { assert_includes _1[:output], "AWS did not say what app-training-fg is on" }
    [by_a_deploy, never_started].each do |left|
      assert left[:passed], left[:output]
      assert_empty left[:updates]
    end
    assert_includes by_a_deploy[:output], "it was left as it is"
    # A roll that failed before it changed the service: nothing came back, and nothing is said to have.
    assert_includes never_started[:output], "app-training-fg is on app-training-fg:2 at a count of 0"
    assert_not_includes never_started[:output], "it was left as it is"
    # The one thing the step is for could not be done: it fails, and says what to do by hand.
    assert_not refused[:passed]
    assert_empty refused[:updates]
    assert_includes refused[:output], "Set app-training-fg to a count of 0 by hand"
    # A task definition holds credentials.
    [by_hand, by_a_deploy, never_ran].each { assert_not_includes _1[:output], "kept-out-of-the-log" }
  end

  # A re-run reads staging again, so it could release a commit nobody chose.
  test "a re-run is refused before the job signs in to AWS" do
    steps = steps_of("deploy.yml")
    at = steps.index { _1["if"] == "${{ github.run_attempt != '1' }}" }

    assert at
    assert_operator at, :<, steps.index { action?(_1, SIGN_IN_ACTION) }
    output, status = Open3.capture2e(*BASH, steps[at]["run"])
    assert_not status.success?
    assert_includes output, "A re-run would promote whatever staging runs now"
  end

  test "each deploy step outlasts its wait, and the job outlasts every step that waits within one AWS session" do
    WORKFLOWS.each do |file, job|
      steps = steps_of(file)
      deploys = steps.select { action?(_1, DEPLOY_ACTION) }
      waits = steps.select { _1["run"].to_s.include?("aws ecs wait") }
      job_minutes = workflow(file).dig("jobs", job, "timeout-minutes")

      deploys.each do |deploy|
        assert_equal true, deploy.dig("with", "wait-for-service-stability"), file
        assert_operator deploy["timeout-minutes"], :>, deploy.dig("with", "wait-for-minutes"), file
      end
      # A wait with no limit of its own could outlast the job, and a job that runs out of time is
      # cancelled: the step after a failed training roll would then never run.
      waits.each { assert _1["timeout-minutes"], "#{file}: #{_1["name"]}" }
      assert_operator job_minutes, :>, steps.sum { _1["timeout-minutes"].to_i }, file
      # The deploy role's session lasts an hour, and a job that signs in once cannot outlive it.
      assert_equal 1, steps.count { action?(_1, SIGN_IN_ACTION) }, file
      assert_operator job_minutes, :<=, 60, file
    end
  end

  private

  # A training family's web container carries the clone source's name and login, as the build needs.
  def task_definition(family = "app-staging-fg")
    definition = {
      "family" => family,
      "cpu" => "256",
      "memory" => "2048",
      "containerDefinitions" => [
        {
          "name" => "web",
          "image" => WEB_IMAGE,
          "essential" => true,
          "cpu" => 0,
          "portMappings" => [{ "containerPort" => 80, "hostPort" => 80, "protocol" => "tcp" }],
          "environment" => [{ "name" => "RAILS_ENV", "value" => "production" }],
          "logConfiguration" => { "logDriver" => "awslogs", "options" => { "awslogs-stream-prefix" => "ecs" } }
        }
      ]
    }
    return definition unless family.end_with?("-training-fg")

    web = definition["containerDefinitions"].first
    web["environment"] += %w[HOST_NAME DATABASE_NAME USER_NAME].map { { "name" => "RANGER_DB_CLONE_FROM_#{_1}", "value" => "rangers" } }
    web["secrets"] = [{ "name" => "RANGER_DB_CLONE_FROM_PASSWORD", "valueFrom" => "arn:aws:ssm:us-west-2:123456789012:parameter/p" }]
    definition
  end

  def containers(definition)
    definition["containerDefinitions"].index_by { _1["name"] }
  end

  def workflow(file)
    (@workflows ||= {})[file] ||= YAML.load_file(Rails.root.join(".github/workflows", file))
  end

  def steps_of(file)
    workflow(file).dig("jobs", WORKFLOWS.fetch(file), "steps")
  end

  def action?(step, action)
    step.to_h["uses"].to_s.start_with?(action)
  end

  # The one script every use carries, taken from the staging job.
  def step_script
    steps_of("cicd.yml").find { _1["name"] == "Add the migrate container" }["run"]
  end

  # The task definition the step wrote. A step that fails, fails the test.
  def run_step(definition)
    passed, output, result = execute_step(definition)

    assert passed, output
    result
  end

  # What the step printed as it stopped the deploy. A step that passes, fails the test.
  def step_failure(definition)
    passed, output, = execute_step(definition)

    assert_not passed, "the step let this task definition through"
    output
  end

  # AWS_ECS_SERVICE is set the way deploy.yml's job sets it, for production, whichever family the
  # file is for: the step goes by the family in the file.
  def execute_step(definition)
    Dir.mktmpdir do |dir|
      rendered = File.join(dir, "task-definition-rendered.json")
      github_output = File.join(dir, "github_output")
      File.write(rendered, JSON.generate(definition))
      env = { "RENDERED" => rendered, "GITHUB_OUTPUT" => github_output, "AWS_ECS_CONTAINER_NAME" => "web" }
      env["AWS_ECS_SERVICE"] = "app-production-fg"
      output, status = Open3.capture2e(env, *BASH, step_script)
      written = File.read(github_output)[/\Atask-definition=(.+)$/, 1] if status.success?

      [status.success?, output, written && JSON.parse(File.read(written))]
    end
  end

  # What the check printed as it refused the roll, or nil when it let the roll go on, for a training
  # service that AWS describes as given. With nil, AWS has no such service.
  def refusal(script, service)
    result = with_fake_aws(script, service)

    result[:output] unless result[:passed]
  end

  # What the step that stops training did, for a service AWS describes as given whose task
  # definition has these containers. `broken` is how the stand-in is broken.
  def stopping(script, service, names, broken: [])
    with_fake_aws(script, service, containers: names, broken:)
  end

  # What the step after a failed training roll did, with the service left on a task definition that
  # has these containers, and `noted` as what the step that stopped training wrote down before the
  # roll. With nil for the containers, AWS has no such service. `count` is the count the service is
  # at, and `broken` how the stand-in is broken.
  def after_a_failed_roll(script, names, noted:, count: 1, broken: [])
    service = names && { "taskDefinition" => TRAINING_REVISION, "desiredCount" => count }
    with_fake_aws(script, service, containers: names, env: { "FALLBACK_BUILDS" => noted }, broken:)
  end

  # Runs a step's script against the stand-in for the AWS CLI: what it printed, whether it passed,
  # the changes and the waits it asked AWS for, and what it noted for a later step.
  def with_fake_aws(script, service, containers: [], env: {}, broken: [])
    Dir.mktmpdir do |dir|
      secret = [{ "name" => "RANGER_DB_PASSWORD", "value" => "kept-out-of-the-log" }]
      definition = { "containerDefinitions" => containers.to_a.map { { "name" => _1, "environment" => secret } } }
      File.write(File.join(dir, "answer.json"), JSON.generate("services" => [service].compact))
      File.write(File.join(dir, "task-definition.json"), JSON.generate("taskDefinition" => definition))
      File.write(File.join(dir, "aws"), FAKE_AWS, perm: 0o755)
      broken.each { FileUtils.touch(File.join(dir, _1)) }
      env = env.merge("PATH" => "#{dir}:#{ENV.fetch("PATH")}", "AWS_ECS_CLUSTER" => "cluster",
                      "AWS_ECS_TRAINING_SERVICE" => "app-training-fg", "GITHUB_OUTPUT" => File.join(dir, "github_output"))
      output, status = Open3.capture2e(env, *BASH, script)
      written = ->(name) { File.exist?(File.join(dir, name)) ? File.readlines(File.join(dir, name), chomp: true) : [] }

      { output:, passed: status.success?, updates: written["updates"], waits: written["waits"].size,
        noted: written["github_output"].grep(/\Afallback-builds=/).last.to_s.delete_prefix("fallback-builds=") }
    end
  end
end
