defmodule Aesir.ZoneServer.Mmo.Skills.Alchemist.AmSpheremine do
  @moduledoc """
  Summons a Marine Sphere at the targeted map cell for thirty seconds.

  At most three of the caster's own spheres may stand on the caster's map; the
  cast is refused at its begin, so a rejected cast spends neither SP nor its
  Marine Sphere Bottle.

  Renewal: a 1.6 s cast plus 0.4 s fixed. Pre-renewal: a 2 s cast. Costs, delay,
  and lifetimes are shared.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 233,
    name: :am_spheremine,
    display_name: "Sphere Mine",
    max_level: 5,
    target_type: :ground,
    shows_own_effect: true,
    damage_type: :no_damage,
    range: 1,
    sp_cost: List.duplicate(10, 5),
    item_cost: [%{id: 7_138, amount: 1}],
    cast_time: [renewal: List.duplicate(1_600, 5), pre_renewal: List.duplicate(2_000, 5)],
    fixed_cast_time: [renewal: List.duplicate(400, 5), pre_renewal: []],
    after_cast_delay: List.duplicate(500, 5),
    damage_kind: :none

  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @behaviour Active

  @mob_id 1_142
  @cap 3

  @doc "The cast-begin cap: fewer than three of the caster's spheres on its map."
  @impl Active
  @spec begin_attempt(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, :summon_cap_reached}
  def begin_attempt(
        %{character_id: owner_id, map_name: map_name} = caster,
        {:ground, _x, _y},
        _level,
        _definition
      ) do
    {_spheres, mines} = UnitRegistry.count_owned_summons(owner_id, map_name, :sphere, @mob_id)

    if mines < @cap, do: {:ok, caster}, else: {:error, :summon_cap_reached}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  @spec validate(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, :invalid_target}
  def validate(%PlayerState{}, {:ground, _x, _y}, _level, _definition), do: :ok
  def validate(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(caster, {:ground, x, y}, level, _definition) do
    case Coordinator.summon_mob(caster.map_name, @mob_id, x, y,
           owner_player_id: caster.character_id,
           summon_kind: :sphere,
           summon_level: level,
           lifetime_ms: 30_000,
           no_exp: true,
           no_drops: false
         ) do
      {:ok, _instance_id} ->
        {:ok, caster}

      # A failed spawn summons nothing without failing the cast: the reference
      # only enters its setup block when the spawn returned a mob.
      {:error, _reason} ->
        {:ok, caster}
    end
  end

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}
end
