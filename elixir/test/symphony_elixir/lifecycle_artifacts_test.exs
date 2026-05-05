defmodule SymphonyElixir.LifecycleArtifactsTest do
  use SymphonyElixir.TestSupport

  test "workspace creation writes v1 lifecycle artifacts for an issue" do
    workspace_root =
      Path.join(
        System.tmp_dir!(),
        "symphony-elixir-lifecycle-artifacts-#{System.unique_integer([:positive])}"
      )

    try do
      write_workflow_file!(Workflow.workflow_file_path(), workspace_root: workspace_root)

      issue = %Issue{
        id: "issue-123",
        identifier: "KAI-123",
        title: "Fix broken route",
        description: "Route returns 404 despite navigation link.",
        state: "Todo",
        priority: 2,
        branch_name: "kai-123-fix-broken-route",
        url: "https://linear.app/kairox/issue/KAI-123",
        labels: ["bug", "frontend"],
        blocked_by: [],
        created_at: ~U[2026-05-01 00:00:00Z],
        updated_at: ~U[2026-05-02 00:00:00Z]
      }

      assert {:ok, workspace} = Workspace.create_for_issue(issue)

      symphony_dir = Path.join(workspace, ".symphony")
      assert File.dir?(symphony_dir)

      assert {:ok, issue_json} = Jason.decode(File.read!(Path.join(symphony_dir, "issue.json")))
      assert issue_json["id"] == "issue-123"
      assert issue_json["identifier"] == "KAI-123"
      assert issue_json["title"] == "Fix broken route"
      assert issue_json["state"] == "Todo"
      assert issue_json["labels"] == ["bug", "frontend"]

      assert {:ok, lifecycle_json} = Jason.decode(File.read!(Path.join(symphony_dir, "lifecycle.json")))
      assert lifecycle_json["schema_version"] == 1
      assert lifecycle_json["issue_identifier"] == "KAI-123"
      assert lifecycle_json["phase"] == "ready"
      assert lifecycle_json["readiness"] == "ready"
      assert lifecycle_json["branch_name"] == "kai-123-fix-broken-route"
      assert lifecycle_json["pr_url"] == nil
      assert is_binary(lifecycle_json["updated_at"])

      brief = File.read!(Path.join(symphony_dir, "brief.md"))
      assert brief =~ "# Implementation Brief — KAI-123"
      assert brief =~ "Fix broken route"
      assert brief =~ "Route returns 404 despite navigation link."
      assert brief =~ "## Acceptance Criteria"
      assert brief =~ "## Validation Plan"

      validation = File.read!(Path.join(symphony_dir, "validation.md"))
      assert validation =~ "# Validation Report — KAI-123"
      assert validation =~ "Status: pending"
      assert validation =~ "Failure taxonomy"
      assert validation =~ "change | pre-existing | environment | dependency | permission | timeout | unknown"

      pr = File.read!(Path.join(symphony_dir, "pr.md"))
      assert pr =~ "# PR Handoff — KAI-123"
      assert pr =~ "Status: not_started"
      assert pr =~ "## Summary"
      assert pr =~ "## Validation"

      events = File.read!(Path.join(symphony_dir, "events.jsonl"))
      assert [event_line] = String.split(events, "\n", trim: true)
      assert {:ok, event} = Jason.decode(event_line)
      assert event["event"] == "lifecycle_artifacts_initialized"
      assert event["issue_identifier"] == "KAI-123"
    after
      File.rm_rf(workspace_root)
    end
  end

  test "workspace creation marks empty issue descriptions as needs_spec" do
    workspace_root =
      Path.join(
        System.tmp_dir!(),
        "symphony-elixir-lifecycle-needs-spec-#{System.unique_integer([:positive])}"
      )

    try do
      write_workflow_file!(Workflow.workflow_file_path(), workspace_root: workspace_root)

      issue = %Issue{id: "issue-456", identifier: "KAI-456", title: "Ambiguous work", description: "", state: "Todo"}

      assert {:ok, workspace} = Workspace.create_for_issue(issue)
      assert {:ok, lifecycle_json} = Jason.decode(File.read!(Path.join([workspace, ".symphony", "lifecycle.json"])))
      assert lifecycle_json["phase"] == "needs_spec"
      assert lifecycle_json["readiness"] == "needs_spec"

      brief = File.read!(Path.join([workspace, ".symphony", "brief.md"]))
      assert brief =~ "Readiness: needs_spec"
      assert brief =~ "Missing issue description"
    after
      File.rm_rf(workspace_root)
    end
  end

  test "observability state includes lifecycle phase from workspace artifacts" do
    workspace_root =
      Path.join(
        System.tmp_dir!(),
        "symphony-elixir-lifecycle-presenter-#{System.unique_integer([:positive])}"
      )

    try do
      write_workflow_file!(Workflow.workflow_file_path(), workspace_root: workspace_root)

      issue = %Issue{
        id: "issue-789",
        identifier: "KAI-789",
        title: "Ready work",
        description: "Enough context to run.",
        state: "In Progress"
      }

      assert {:ok, workspace} = Workspace.create_for_issue(issue)

      orchestrator_name = Module.concat(__MODULE__, :LifecyclePresenterOrchestrator)
      {:ok, pid} = Orchestrator.start_link(name: orchestrator_name)

      on_exit(fn ->
        if Process.alive?(pid) do
          Process.exit(pid, :normal)
        end
      end)

      initial_state = :sys.get_state(pid)

      running_entry = %{
        pid: self(),
        ref: make_ref(),
        identifier: issue.identifier,
        issue_id: issue.id,
        issue: issue,
        state: issue.state,
        workspace_path: workspace,
        worker_host: nil,
        session_id: nil,
        turn_count: 0,
        last_codex_message: nil,
        last_codex_timestamp: nil,
        last_codex_event: nil,
        codex_input_tokens: 0,
        codex_output_tokens: 0,
        codex_total_tokens: 0,
        codex_app_server_pid: nil,
        started_at: DateTime.utc_now()
      }

      :sys.replace_state(pid, fn _ ->
        initial_state
        |> Map.put(:running, %{issue.id => running_entry})
        |> Map.put(:claimed, MapSet.put(initial_state.claimed, issue.id))
      end)

      payload = SymphonyElixirWeb.Presenter.state_payload(orchestrator_name, 1_000)
      assert [running_payload] = payload.running
      assert running_payload.lifecycle.phase == "ready"
      assert running_payload.lifecycle.readiness == "ready"
      assert running_payload.lifecycle.validation_status == nil
      assert running_payload.lifecycle.artifacts_path == Path.join(workspace, ".symphony")
    after
      File.rm_rf(workspace_root)
    end
  end
end
