defmodule SymphonyElixir.LifecycleArtifacts do
  @moduledoc """
  Writes the minimal SDLC V1 lifecycle artifacts into a workspace.
  """

  alias SymphonyElixir.Linear.Issue

  @artifact_dir ".symphony"

  @type worker_host :: String.t() | nil

  @spec initialize(Path.t(), map() | String.t() | nil, worker_host()) :: :ok | {:error, term()}
  def initialize(workspace, issue_or_identifier, nil) when is_binary(workspace) do
    issue = normalize_issue(issue_or_identifier)
    artifact_dir = Path.join(workspace, @artifact_dir)

    with :ok <- File.mkdir_p(artifact_dir),
         :ok <- write_json(Path.join(artifact_dir, "issue.json"), issue_payload(issue)),
         :ok <- write_json(Path.join(artifact_dir, "lifecycle.json"), lifecycle_payload(issue)),
         :ok <- File.write(Path.join(artifact_dir, "brief.md"), brief(issue)),
         :ok <- File.write(Path.join(artifact_dir, "validation.md"), validation_report(issue)),
         :ok <- File.write(Path.join(artifact_dir, "pr.md"), pr_handoff(issue)),
         :ok <- append_event(Path.join(artifact_dir, "events.jsonl"), issue) do
      :ok
    end
  end

  def initialize(_workspace, _issue_or_identifier, worker_host) when is_binary(worker_host) do
    :ok
  end

  @spec artifact_dirname() :: String.t()
  def artifact_dirname, do: @artifact_dir

  @spec read_lifecycle(Path.t()) :: map() | nil
  def read_lifecycle(workspace) when is_binary(workspace) do
    path = Path.join([workspace, @artifact_dir, "lifecycle.json"])

    with {:ok, contents} <- File.read(path),
         {:ok, payload} <- Jason.decode(contents) do
      %{
        phase: Map.get(payload, "phase"),
        readiness: Map.get(payload, "readiness"),
        readiness_reason: Map.get(payload, "readiness_reason"),
        validation_status: Map.get(payload, "validation_status"),
        blocker_reason: Map.get(payload, "blocker_reason"),
        pr_url: Map.get(payload, "pr_url"),
        artifacts_path: Path.dirname(path),
        updated_at: Map.get(payload, "updated_at")
      }
    else
      _ -> nil
    end
  end

  def read_lifecycle(_workspace), do: nil

  defp write_json(path, payload) do
    File.write(path, Jason.encode_to_iodata!(payload, pretty: true))
  end

  defp append_event(path, issue) do
    event = %{
      event: "lifecycle_artifacts_initialized",
      issue_identifier: issue.identifier,
      phase: readiness(issue),
      occurred_at: timestamp()
    }

    File.write(path, [Jason.encode_to_iodata!(event), "\n"], [:append])
  end

  defp issue_payload(issue) do
    %{
      id: issue.id,
      identifier: issue.identifier,
      title: issue.title,
      description: issue.description,
      priority: issue.priority,
      state: issue.state,
      branch_name: issue.branch_name,
      url: issue.url,
      labels: issue.labels,
      blocked_by: issue.blocked_by,
      created_at: datetime_to_iso8601(issue.created_at),
      updated_at: datetime_to_iso8601(issue.updated_at)
    }
  end

  defp lifecycle_payload(issue) do
    readiness = readiness(issue)

    %{
      schema_version: 1,
      issue_id: issue.id,
      issue_identifier: issue.identifier,
      phase: readiness,
      readiness: readiness,
      readiness_reason: readiness_reason(issue),
      branch_name: issue.branch_name,
      pr_url: nil,
      validation_status: nil,
      blocker_reason: blocker_reason(issue),
      updated_at: timestamp()
    }
  end

  defp brief(issue) do
    readiness = readiness(issue)
    readiness_reason = readiness_reason(issue)
    description = blank_to_placeholder(issue.description, "No issue description provided.")

    """
    # Implementation Brief — #{issue.identifier}

    Readiness: #{readiness}
    Reason: #{readiness_reason}

    ## Problem

    #{blank_to_placeholder(issue.title, "Untitled issue")}

    ## Context

    #{description}

    ## Acceptance Criteria

    - [ ] Preserve existing behavior outside this issue's scope.
    - [ ] Implement the smallest safe change that satisfies the issue.
    - [ ] Leave a reviewable diff and document any uncertainty.

    ## Non-Goals

    - Do not broaden scope beyond the issue.
    - Do not merge automatically.

    ## Validation Plan

    - [ ] Run the relevant targeted tests or build command.
    - [ ] Record results in `.symphony/validation.md`.
    - [ ] Classify failures as change, pre-existing, environment, dependency, permission, timeout, or unknown.
    """
  end

  defp validation_report(issue) do
    """
    # Validation Report — #{issue.identifier}

    Status: pending

    ## Commands

    - [ ] Record each validation command before handoff.

    ## Results

    - Pending validation run.

    ## Failure taxonomy

    Classify each failure as: change | pre-existing | environment | dependency | permission | timeout | unknown

    ## Notes

    - Keep this file updated before PR handoff or Linear transition.
    """
  end

  defp pr_handoff(issue) do
    """
    # PR Handoff — #{issue.identifier}

    Status: not_started

    ## Summary

    - Pending implementation summary.

    ## Validation

    - Pending validation evidence.

    ## Links

    - Issue: #{blank_to_placeholder(issue.url, "No issue URL recorded.")}
    - PR: not_created
    """
  end

  defp readiness(issue) do
    cond do
      not Enum.empty?(issue.blocked_by) -> "blocked"
      blank?(issue.description) -> "needs_spec"
      true -> "ready"
    end
  end

  defp readiness_reason(issue) do
    cond do
      not Enum.empty?(issue.blocked_by) -> "Issue has unresolved blockers"
      blank?(issue.description) -> "Missing issue description"
      true -> "Issue has enough title/description context for an initial agent run"
    end
  end

  defp blocker_reason(issue) do
    if Enum.empty?(issue.blocked_by), do: nil, else: readiness_reason(issue)
  end

  defp normalize_issue(%Issue{} = issue), do: issue

  defp normalize_issue(%{id: _id, identifier: _identifier} = issue) do
    struct(Issue, Map.take(issue, Map.keys(%Issue{})))
  end

  defp normalize_issue(identifier) when is_binary(identifier) do
    %Issue{identifier: identifier, labels: [], blocked_by: []}
  end

  defp normalize_issue(_issue_or_identifier) do
    %Issue{identifier: "issue", labels: [], blocked_by: []}
  end

  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(nil), do: true
  defp blank?(_value), do: false

  defp blank_to_placeholder(value, placeholder) when is_binary(value) do
    case String.trim(value) do
      "" -> placeholder
      trimmed -> trimmed
    end
  end

  defp blank_to_placeholder(_value, placeholder), do: placeholder

  defp datetime_to_iso8601(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)
  defp datetime_to_iso8601(_datetime), do: nil

  defp timestamp do
    DateTime.utc_now()
    |> DateTime.truncate(:second)
    |> DateTime.to_iso8601()
  end
end
