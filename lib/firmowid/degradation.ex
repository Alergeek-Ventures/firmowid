defmodule Firmowid.Degradation do
  @moduledoc """
  Reports to Sentry a failure, usually of an external service, that the user does not
  see as an error, because the feature degrades instead: it leaves a detail out, falls
  back to manual entry or tries again later.

  Nothing crashes on that path, so nothing else would report it, and a broken
  integration would go unnoticed. Sentry's privacy filter drops error messages, so
  the feature and the error kind go as tags, and the caller's stacktrace keeps
  different features in separate issues. A new issue rings #firmowid-dzwonki.

  A failure of a background job also passes its `oban_worker` and `organization_id` as
  tags: the watch over production errors tells by them which organization is affected.
  """

  alias Firmowid.ErrorKind
  alias Firmowid.Sentry

  defmodule DegradedFeatureError do
    @moduledoc "The Sentry event of a feature that degraded instead of failing."
    defexception [:feature]

    @impl true
    def message(%{feature: feature}), do: "Feature degraded: #{feature}"
  end

  @doc """
  Reports that `feature` degraded because of `error`.

  `:tags` adds tags that Sentry's privacy filter keeps (`Firmowid.Sentry`). `:stacktrace`
  replaces the caller's one where a single caller reports failures that belong in separate issues.
  """
  @spec report(term(), atom(), tags: map(), stacktrace: Exception.stacktrace()) :: :ok
  def report(error, feature, opts \\ []) do
    {:current_stacktrace, [_process_info, _report | caller]} =
      Process.info(self(), :current_stacktrace)

    tags = %{source: "degradation", action: feature, error_kind: ErrorKind.classify(error)}

    Sentry.capture_exception(%DegradedFeatureError{feature: feature},
      stacktrace: Keyword.get(opts, :stacktrace, caller),
      event_source: :degradation,
      tags: opts |> Keyword.get(:tags, %{}) |> Map.merge(tags)
    )

    :ok
  end
end
