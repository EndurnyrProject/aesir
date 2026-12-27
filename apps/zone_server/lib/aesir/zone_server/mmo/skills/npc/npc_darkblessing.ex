defmodule Aesir.ZoneServer.Mmo.Skills.Npc.NpcDarkblessing do
  @moduledoc "Dark Blessing has a 50% plus 5% per level chance to leave 1 HP without draining SP."
  use Aesir.ZoneServer.Mmo.Skill,
    id: 203,
    name: :npc_darkblessing,
    display_name: "Dark Blessing",
    max_level: 10,
    requires: [],
    is_npc: true,
    target_type: :target_enemy,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    element: :shadow,
    status: :sc_coma

  alias Aesir.ZoneServer.Mmo.Combat.Coma
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Effect

  @behaviour Active

  @impl Active
  def cast(caster, target, level, definition) do
    {type, id} = Active.target_unit_ref(caster, target)

    result =
      case Coma.attempt(type, id, rate: 5_000 + 500 * level, preserve_sp: true) do
        :applied -> :ok
        :resisted -> {:error, :resisted}
      end

    Effect.show(caster, target, level, definition, result)
    {:ok, caster}
  end
end
