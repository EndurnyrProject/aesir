defmodule Aesir.ZoneServer.Mmo.Skills.Blacksmith.BsOverthrust do
  @moduledoc """
  Power-Thrust (BS_OVERTHRUST). Raises physical attack for the caster and every
  same-map party member holding a weapon within the default 14-cell area, for 20 s
  per level and 18 down to 10 SP; a Hilt Binding caster adds 10% duration.

  The caster gets one start with its own rate, 5% per level; a refused start
  still leaves the cast with its requirement paid. Renewal recipients get 5% at levels 1 and 2,
  10% at 3 and 4, and 15% at 5; pre-renewal recipients get a flat 5%. Pre-renewal
  also adds a 0.1% natural self-weapon break risk on the buff holder's weapon
  hits through the shared hit stage; Renewal adds no such risk.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 113,
    name: :bs_overthrust,
    display_name: "Power-Thrust",
    max_level: 5,
    target_type: :self,
    shows_own_effect: true,
    effect_source: :target,
    splash_radius: 14,
    sp_cost: [18, 16, 14, 12, 10],
    duration: [20_000, 40_000, 60_000, 80_000, 100_000],
    status: :sc_overthrust,
    require_weapon: [
      :book,
      :bow,
      :dagger,
      :gatling,
      :grenade,
      :huuma,
      :katar,
      :knuckle,
      :mace,
      :musical,
      :one_handed_axe,
      :one_handed_spear,
      :one_handed_sword,
      :revolver,
      :rifle,
      :shotgun,
      :staff,
      :two_handed_axe,
      :two_handed_mace,
      :two_handed_spear,
      :two_handed_staff,
      :two_handed_sword,
      :whip
    ],
    damage_splash: true

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.PartyBuff
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, :self, level, definition) do
    duration =
      PartyBuff.duration_for_caster(caster, Definition.table_at_level(definition.duration, level))

    params = [
      val1: recipient_rate(level),
      caster_id: caster_id,
      duration: duration,
      own: [val1: level * 5, val2: 1]
    ]

    PartyBuff.apply(
      caster,
      definition,
      level,
      params,
      &PartyBuff.wields_any?(&1, definition.require_weapon)
    )

    {:ok, caster}
  end

  # Party recipients get 5, 10, or 15% by level band in renewal and a flat 5% in classic.
  defp recipient_rate(level) do
    case GameMode.mode() do
      :renewal -> div(level + 1, 2) * 5
      :pre_renewal -> 5
    end
  end
end
