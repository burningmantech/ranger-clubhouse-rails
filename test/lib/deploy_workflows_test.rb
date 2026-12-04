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
  # about whichever task definition it is asked for, and writes down each change it is told to make.
  FAKE_AWS = <<~'SH'
    #!/bin/sh
    here=$(dirname "$0")
    case "$*" in
      *"ecs update-service"*) echo "$*" >> "$here/updates"; echo '{"service": {"desiredCount": 0}}' ;;
      *"ecs describe-task-definition"*) cat "$here/task-definition.json" ;;
      *"--services app-training-fg"*) cat "$here/answer.json" ;;
      *) echo '{"services": []}' ;;
    esac
  SH
  TRAINING_REVISION = "arn:aws:ecs:us-west-2:123456789012:task-definition/app-training-fg:2"

  test "every use of the step reads its own render and feeds its own deploy" do
    services = WORKFLOWS.keys.index_with do |file|
      steps = steps_of(file)
      ids = steps.filter_map { _1["id"] }

      assert_equal ids.uniq, ids, file
      steps.each_index.select { steps[_1]["run"] == step_script }.map do |at|
        render, step, deploy = steps.values_at(at - 1, at, at + 1)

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

  test "the task definition's family picks the migrate container's command" do
    commands = { "app-staging-fg" => "deploy:migrate", "app-production-fg" => "deploy:migrate", "app-training-fg" => "deploy:training_db" }

    commands.each do |family, task|
      migrate = containers(run_step(task_definition.merge("family" => family)))["migrate"]

      assert_equal ["bin/rails", task], migrate["command"], family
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

  # The training build reloads tables the old task would still be serving, and two builds at once
  # share one working database.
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

  # Training's build needs a task to run in, and two tasks would build side by side. The other two
  # services keep the count AWS holds: a count written here would scale production to it.
  test "only the training roll sets the task count, and sets it to one" do
    counts = WORKFLOWS.keys.flat_map do |file|
      steps_of(file).select { action?(_1, DEPLOY_ACTION) }.map { [file, _1.dig("with", "service"), _1.dig("with", "desired-count")] }
    end

    assert_equal [
      ["cicd.yml", "${{ env.AWS_ECS_SERVICE }}", nil],
      ["deploy.yml", "${{ env.AWS_ECS_SERVICE }}", nil],
      ["deploy.yml", "${{ env.AWS_ECS_TRAINING_SERVICE }}", 1]
    ], counts
  end

  # A failed build puts the service back on the task definition of its last completed deployment,
  # at the count the roll set. One registered by hand has no migrate container, so its server would
  # start on a database nothing built; until a first build has passed there is no other to go back to.
  test "a failed training roll stops a server whose task definition has no migrate container" do
    steps = steps_of("deploy.yml")
    at = steps.index { _1["name"] == "Stop a training server that nothing built a database for" }

    assert at
    roll = steps[at - 1]
    assert action?(roll, DEPLOY_ACTION)
    assert_equal "${{ env.AWS_ECS_TRAINING_SERVICE }}", roll.dig("with", "service")
    assert_equal "${{ failure() && steps.#{roll.fetch("id")}.outcome == 'failure' }}", steps[at]["if"]

    by_hand = after_a_failed_roll(steps[at]["run"], %w[web])
    by_a_deploy = after_a_failed_roll(steps[at]["run"], %w[web migrate])
    unanswered = after_a_failed_roll(steps[at]["run"], nil)

    assert by_hand[:passed], by_hand[:output]
    assert_equal ["ecs update-service --cluster cluster --service app-training-fg --desired-count 0 --output json"], by_hand[:updates]
    assert_includes by_hand[:output], "app-training-fg is on app-training-fg:2, which has no migrate container"
    assert_includes by_hand[:output], "It was stopped (count 0)"
    assert by_a_deploy[:passed], by_a_deploy[:output]
    assert_empty by_a_deploy[:updates]
    assert_includes by_a_deploy[:output], "it was left as it is"
    # With no answer about the service there is nothing to go by, so nothing is stopped.
    assert_not unanswered[:passed]
    assert_empty unanswered[:updates]
    # A task definition holds credentials.
    [by_hand, by_a_deploy].each { assert_not_includes _1[:output], "kept-out-of-the-log" }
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

  test "each deploy step outlasts its wait, and the job outlasts its deploys within one AWS session" do
    WORKFLOWS.each do |file, job|
      steps = steps_of(file)
      deploys = steps.select { action?(_1, DEPLOY_ACTION) }
      job_minutes = workflow(file).dig("jobs", job, "timeout-minutes")

      deploys.each do |deploy|
        assert_equal true, deploy.dig("with", "wait-for-service-stability"), file
        assert_operator deploy["timeout-minutes"], :>, deploy.dig("with", "wait-for-minutes"), file
      end
      assert_operator job_minutes, :>, deploys.sum { _1["timeout-minutes"] }, file
      # The deploy role's session lasts an hour, and a job that signs in once cannot outlive it.
      assert_equal 1, steps.count { action?(_1, SIGN_IN_ACTION) }, file
      assert_operator job_minutes, :<=, 60, file
    end
  end

  private

  def task_definition
    {
      "family" => "app-staging-fg",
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
    output, passed, = with_fake_aws(script, service)

    output unless passed
  end

  # What the step after a failed training roll did, with the service left on a task definition that
  # has these containers: what it printed, whether it passed, and the changes it asked AWS for. With
  # nil, AWS has no such service.
  def after_a_failed_roll(script, names)
    secret = [{ "name" => "RANGER_DB_PASSWORD", "value" => "kept-out-of-the-log" }]
    definition = { "containerDefinitions" => names.to_a.map { { "name" => _1, "environment" => secret } } }
    output, passed, updates = with_fake_aws(script, names && { "taskDefinition" => TRAINING_REVISION }, definition)

    { output:, passed:, updates: }
  end

  def with_fake_aws(script, service, task_definition = {})
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "answer.json"), JSON.generate("services" => [service].compact))
      File.write(File.join(dir, "task-definition.json"), JSON.generate("taskDefinition" => task_definition))
      File.write(File.join(dir, "aws"), FAKE_AWS, perm: 0o755)
      env = { "PATH" => "#{dir}:#{ENV.fetch("PATH")}", "AWS_ECS_CLUSTER" => "cluster", "AWS_ECS_TRAINING_SERVICE" => "app-training-fg" }
      output, status = Open3.capture2e(env, *BASH, script)
      updates = File.join(dir, "updates")

      [output, status.success?, File.exist?(updates) ? File.readlines(updates, chomp: true) : []]
    end
  end
end
