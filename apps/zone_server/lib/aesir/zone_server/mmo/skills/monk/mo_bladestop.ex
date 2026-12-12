defmodule Aesir.ZoneServer.Mmo.Skills.Monk.MoBladestop do
  @moduledoc """
  Root (MO_BLADESTOP), a self-cast that arms the single-use `sc_bladestop_wait`
  ready stance carrying the Monk's Root level; the next eligible melee swing
  against the Monk is caught and establishes the paired Root.

  Renewal: a 0.5 s delay and a 3 s cooldown; the hold lasts 10 s (2 s on a boss).
  Pre-renewal: no delay or cooldown; bosses cannot be caught and the hold lasts
  10 s plus 10 s per level.
  """
  @profile Aesir.ZoneServer.Mmo.Skills.Monk.Formulas.root_profile()

  use Aesir.ZoneServer.Mmo.Skill,
    shows_own_effect: true,
    id: 269,
    name: :mo_bladestop,
    # Every weapon but a bow or a two-handed staff.
    require_weapon: [
      :fist,
      :dagger,
      :one_handed_sword,
      :two_handed_sword,
      :one_handed_spear,
      :two_handed_spear,
      :one_handed_axe,
      :two_handed_axe,
      :mace,
      :two_handed_mace,
      :staff,
      :knuckle,
      :musical,
      :whip,
      :book,
      :katar,
      :revolver,
      :rifle,
      :gatling,
      :shotgun,
      :grenade,
      :huuma
    ],
    status: :sc_bladestop_wait,
    display_name: "Root",
    max_level: 5,
    duration2: [
      renewal: List.duplicate(10_000, 5),
      pre_renewal: [20_000, 30_000, 40_000, 50_000, 60_000]
    ],
    target_type: :self,
    damage_type: :no_damage,
    sp_cost: List.duplicate(@profile.sp_cost, 5),
    sphere_cost: List.duplicate(@profile.sphere_cost, 5),
    after_cast_delay: [renewal: List.duplicate(@profile.after_cast_delay, 5), pre_renewal: []],
    cooldown: [renewal: List.duplicate(@profile.cooldown, 5), pre_renewal: []],
    duration: [500, 700, 900, 1_100, 1_300]

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, :self, level, definition) do
    params = [
      val1: level,
      caster_id: caster_id,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    outcome = StatusInterpreter.apply_status(:player, caster_id, :sc_bladestop_wait, params)
    Effect.show(caster, :self, level, definition, outcome)
    {:ok, caster}
  end
end
