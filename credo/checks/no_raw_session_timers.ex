defmodule Aesir.Credo.Check.NoRawSessionTimers do
  @moduledoc """
  Flags native timer calls in code that runs inside a player session. Such a
  timer stays on its node when the player moves to another one. `SessionTimers`
  arms the same timer so that it moves with the player, and arms a plain one in
  any other process, so code shared with monster sessions uses it too.
  """

  use Credo.Check,
    base_priority: :high,
    category: :warning,
    param_defaults: [
      files: %{
        included: [
          "apps/zone_server/lib/aesir/zone_server/mmo/combat/",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill.ex",
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/",
          "apps/zone_server/lib/aesir/zone_server/mmo/skills/",
          "apps/zone_server/lib/aesir/zone_server/unit/hit_stop.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/homunculus/",
          "apps/zone_server/lib/aesir/zone_server/unit/pet/",
          "apps/zone_server/lib/aesir/zone_server/unit/player/"
        ],
        excluded: [
          # Its own process.
          "apps/zone_server/lib/aesir/zone_server/mmo/skill/unit/manager.ex",
          # The one place that arms native timers.
          "apps/zone_server/lib/aesir/zone_server/unit/player/session_timers.ex"
        ]
      }
    ],
    explanations: [check: "Arm, cancel and read a session's timers through `SessionTimers`."]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @operations [:send_after, :start_timer, :cancel_timer, :read_timer]

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk({{:., _, [{:__aliases__, _, [:Process]}, op]}, meta, _} = ast, issues, im)
       when op in @operations,
       do: {ast, [issue(im, meta, "Process.#{op}") | issues]}

  defp walk({{:., _, [:erlang, op]}, meta, _} = ast, issues, im) when op in @operations,
    do: {ast, [issue(im, meta, ":erlang.#{op}") | issues]}

  defp walk(ast, issues, _im), do: {ast, issues}

  defp issue(issue_meta, meta, trigger) do
    format_issue(issue_meta,
      message:
        "#{trigger} leaves the timer behind when a player changes node; use SessionTimers.",
      trigger: trigger,
      line_no: meta[:line]
    )
  end
end
