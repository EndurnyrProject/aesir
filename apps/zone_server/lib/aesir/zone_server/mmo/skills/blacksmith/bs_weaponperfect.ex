defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsWeaponperfect do
  @moduledoc """
  Weapon Perfection (BS_WEAPONPERFECT). Removes weapon size penalties for the
  caster and every same-map party member within the default 14-cell area, for 10 s
  per level and 18 down to 10 SP; a Hilt Binding caster adds 10% duration.

  Renewal and pre-renewal agree.
  """

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.PartyBuff
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  use Aesir.ZoneServer.Mmo.Skill,
    id: 112,
    name: :bs_weaponperfect,
    display_name: "Weapon Perfection",
    max_level: 5,
    target_type: :self,
    shows_own_effect: true,
    effect_source: :target,
    splash_radius: 14,
    sp_cost: [18, 16, 14, 12, 10],
    duration: [10_000, 20_000, 30_000, 40_000, 50_000],
    status: :sc_weaponperfection,
    damage_splash: true

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, :self, level, definition) do
    params = [
      val1: level,
      caster_id: caster_id,
      duration:
        PartyBuff.duration_for_caster(
          caster,
          Definition.table_at_level(definition.duration, level)
        ),
      own: [val2: 1]
    ]

    PartyBuff.apply(caster, definition, level, params)
    {:ok, caster}
  end
end
