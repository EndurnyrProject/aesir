defmodule Aesir.Credo.Check.NoMapPutOnSessionState do
  @moduledoc """
  Flags `Map.put/3` and `Map.delete/2` with an atom key on a variable named `state`
  under the player unit tree. Optional session slots are real struct fields, set
  and cleared with struct updates (`%{state | key: value}`), never dynamic map keys.
  """

  use Credo.Check,
    base_priority: :high,
    category: :design,
    param_defaults: [
      files: %{
        included: ["apps/zone_server/lib/aesir/zone_server/unit/player/"],
        # Existing violators. This list only shrinks.
        excluded: [
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/combat_action_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/health_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/map_load_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/npc_event_queue.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/npc_interaction_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/npc_shop_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/script_effect_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/skill_text_input_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/trade_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/handlers/warp_handler.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/logout.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/player_session.ex",
          "apps/zone_server/lib/aesir/zone_server/unit/player/session_state.ex"
        ]
      }
    ],
    explanations: [
      check: "Set session state fields with `%{state | key: value}`, not Map.put/Map.delete."
    ]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk(
         {{:., _, [{:__aliases__, _, [:Map]}, fun]}, meta, [{:state, _, ctx}, key | _]} = ast,
         issues,
         im
       )
       when fun in [:put, :delete] and is_atom(ctx) and is_atom(key),
       do: {ast, [issue(im, meta, fun) | issues]}

  defp walk(
         {:|>, meta,
          [{:state, _, ctx}, {{:., _, [{:__aliases__, _, [:Map]}, fun]}, _, [key | _]}]} =
           ast,
         issues,
         im
       )
       when fun in [:put, :delete] and is_atom(ctx) and is_atom(key),
       do: {ast, [issue(im, meta, fun) | issues]}

  defp walk(ast, issues, _im), do: {ast, issues}

  defp issue(issue_meta, meta, fun) do
    format_issue(issue_meta,
      message: "Use a struct update on the session state, not Map.#{fun}.",
      trigger: "Map.#{fun}",
      line_no: meta[:line]
    )
  end
end
