defmodule Aesir.ZoneServer.Mmo.Skills.Taekwon.TkSevenwind do
  @moduledoc """
  Mild Wind (TK_SEVENWIND) endows the caster's weapon with its level's element
  for 5 minutes, in both game modes: earth, wind, water, fire, ghost, dark and
  holy for levels 1 to 7 (Seismic Weapon, Lightning Loader, Frost Weapon,
  Flame Launcher, the ghost and dark endows, and Aspersio). The visual reports
  whether the endow started. Then, whatever the endow's outcome, it starts the
  separate Mild Wind marker (`sc_sevenwind`), which in renewal gives a player's
  status ATK the weapon element.

  A level past 7 has no element, so it starts no endow (the visual reports the
  failure) but still starts the marker. Unlike the Sage endows there is no
  weapon requirement, no success roll and no other target.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 425,
    name: :tk_sevenwind,
    display_name: "Mild Wind",
    requires: [],
    max_level: 7,
    target_type: :self,
    shows_own_effect: true,
    sp_cost: [20, 20, 20, 20, 50, 50, 50],
    duration: List.duplicate(300_000, 7),
    status: :sc_sevenwind

  alias Aesir.Net.SkillEffect
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Broadcast

  @behaviour Active

  @endows %{
    1 => :sc_earthweapon,
    2 => :sc_windweapon,
    3 => :sc_waterweapon,
    4 => :sc_fireweapon,
    5 => :sc_ghostweapon,
    6 => :sc_shadowweapon,
    7 => :sc_aspersio
  }

  @impl Active
  def cast(caster, _target, level, definition) do
    adapter = Caster.for(caster)
    type = adapter.unit_type(caster)
    id = adapter.id(caster)

    params = [
      val1: level,
      caster_id: id,
      source_type: type,
      duration: List.last(definition.duration)
    ]

    endowed? =
      case Map.fetch(@endows, level) do
        {:ok, endow} -> StatusInterpreter.apply_status(type, id, endow, params) == :ok
        :error -> false
      end

    {map_name, x, y} = adapter.position(caster)

    Broadcast.to_in_range(map_name, x, y, Config.view_range(), %SkillEffect{
      skill_id: definition.id,
      level: level,
      src_id: id,
      target_id: id,
      result: if(endowed?, do: 1, else: 0)
    })

    StatusInterpreter.apply_status(type, id, :sc_sevenwind, params)
    {:ok, caster}
  end
end
