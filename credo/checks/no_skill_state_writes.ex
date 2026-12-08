defmodule Aesir.Credo.Check.NoSkillStateWrites do
  @moduledoc """
  Flags writes to a mob's `skill_state` outside `MobState`: a struct update with a
  `skill_state:` key or `Map.put(_, :skill_state, _)`. The mob AI state is set only
  through `MobState.set_state/2`, which resolves attack and chase to their angry forms.
  """

  use Credo.Check,
    base_priority: :high,
    category: :design,
    param_defaults: [
      files: %{excluded: ["apps/zone_server/lib/aesir/zone_server/unit/mob/mob_state.ex"]}
    ],
    explanations: [check: "Change a mob's skill_state only through MobState.set_state/2."]

  alias Credo.IssueMeta
  alias Credo.SourceFile

  @impl true
  def run(%SourceFile{} = source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)
    Credo.Code.prewalk(source_file, &walk(&1, &2, issue_meta))
  end

  defp walk({:%{}, meta, [{:|, _, [_map, updates]}]} = ast, issues, im) when is_list(updates) do
    if Keyword.has_key?(updates, :skill_state),
      do: {ast, [issue(im, meta, "skill_state:") | issues]},
      else: {ast, issues}
  end

  defp walk(
         {{:., _, [{:__aliases__, _, [:Map]}, :put]}, meta, [_map, :skill_state, _]} = ast,
         issues,
         im
       ),
       do: {ast, [issue(im, meta, "Map.put") | issues]}

  defp walk(
         {{:., _, [{:__aliases__, _, [:Map]}, :put]}, meta, [:skill_state, _]} = ast,
         issues,
         im
       ),
       do: {ast, [issue(im, meta, "Map.put") | issues]}

  defp walk(ast, issues, _im), do: {ast, issues}

  defp issue(issue_meta, meta, trigger) do
    format_issue(issue_meta,
      message: "Set a mob's skill_state through MobState.set_state/2.",
      trigger: trigger,
      line_no: meta[:line]
    )
  end
end
