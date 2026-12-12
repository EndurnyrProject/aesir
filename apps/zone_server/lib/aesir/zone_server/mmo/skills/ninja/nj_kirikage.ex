defmodule Aesir.ZoneServer.Mmo.Skills.Ninja.NjKirikage do
  @moduledoc """
  Shadow Slash (NJ_KIRIKAGE). From Hiding, the caster appears next to its
  target, Hiding ends, and it strikes from the new cell with a weapon hit that
  can be critical and always counts as a short attack.

  The landing cell is a random walkable cell around the target, never the
  target's own cell unless no other one is found, and the move checks no path.
  On GvG and battleground maps the caster does not move: Hiding ends and it
  strikes in place. A player's range is Shadow Jump's at its learned level (0
  without it); other casters use the skill's own range.

  Renewal deals `50 + 150 * level` percent split over 3 hits for 10 to 14 SP;
  pre-renewal deals `100 * level` percent in one hit for 14 to 22 SP. The
  critical chance gains `25 + 5 * level` percent in both modes.
  """

  use Aesir.ZoneServer.Mmo.Skill,
    id: 530,
    name: :nj_kirikage,
    shows_own_effect: true,
    range_class: [all: :short],
    display_name: "Shadow Slash",
    max_level: 5,
    requires: [],
    target_type: :target_enemy,
    damage_type: :damage,
    damage_kind: :weapon,
    range: [renewal: [6, 7, 8, 9, 10], pre_renewal: [5, 6, 7, 8, 9]],
    element: :weapon,
    hit_count: [renewal: -3, pre_renewal: 1],
    sp_cost: [renewal: [10, 11, 12, 13, 14], pre_renewal: [14, 16, 18, 20, 22]],
    critical: true,
    allow_when_hidden: true

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.SkillRange
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.ForcedMovement
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Mob.Handlers.MovementHandler
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats

  @behaviour Active

  @shadow_jump 529

  @doc """
  A player's cast starts only from Hiding (the generic failure otherwise);
  other casters need nothing.
  """
  @impl Active
  @spec begin_attempt(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, :hiding_required}
  def begin_attempt(%PlayerState{character_id: id} = caster, _target, _level, _definition) do
    if StatusStorage.has_status?(:player, id, :sc_hiding),
      do: {:ok, caster},
      else: {:error, :hiding_required}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @doc """
  A player reaches as far as Shadow Jump does at its learned level, nothing
  without it; Shadow Jump's range table is this skill's own in both modes.
  Other casters keep the skill's range.
  """
  @impl Active
  @spec effective_range(Active.caster(), pos_integer(), Definition.t(), non_neg_integer()) ::
          non_neg_integer()
  def effective_range(%PlayerState{stats: stats}, _level, definition, _base_range) do
    case Stats.skill_level(stats, @shadow_jump) do
      0 -> 0
      shadow_jump_level -> SkillRange.database_range(definition, shadow_jump_level)
    end
  end

  def effective_range(_caster, _level, _definition, base_range), do: base_range

  @impl Active
  def cast(%{map_name: map} = caster, {:unit, target_ref}, level, definition) do
    with {:ok, _pid, %{map_name: ^map} = target, type} <- TargetResolver.resolve(target_ref),
         {:ok, ^type, {x, y, ^map}} <- target_position(caster, target_ref, target, type) do
      payload = {:strike, target_ref, strike_opts(definition, level)}

      if siege_ground?(caster.map_name),
        do: strike_in_place(caster, payload),
        else: appear(caster, Cell.random_traversable_near(map, {x, y}, 1), payload)
    else
      {:error, _reason} = error -> error
      _off_map -> {:error, :different_map}
    end
  end

  @doc """
  Strikes from the cell a player landed on, once its Hiding ended. A strike
  that misses or finds its target dead or gone leaves the caster as it is.
  """
  @impl Active
  def movement_step(payload, caster, _context) do
    _ = strike(caster, payload)
    {:ok, caster}
  end

  defp strike_opts(definition, level) do
    [
      skill_id: definition.id,
      skill_level: level,
      skill_ratio: skill_ratio(level),
      hit_divisions: Definition.hit_count_at_level(definition, level),
      critical: true,
      critical_rate_bonus: 25 + 5 * level,
      skip_range: true
    ]
  end

  defp skill_ratio(level) do
    case GameMode.mode() do
      :renewal -> 50 + 150 * level
      :pre_renewal -> 100 * level
    end
  end

  defp siege_ground?(map_name),
    do: MapFlags.gvg2?(map_name) or MapFlags.get(map_name, :battleground)

  # The player interpreter already checks placement at cast end; a monster's
  # pinned target can still have a live snapshot after leaving the map.
  defp target_position(%MobState{}, ref, _target, _type),
    do: TargetResolver.resolve_target_position(ref)

  defp target_position(%PlayerState{}, _ref, target, type),
    do: {:ok, type, {target.x, target.y, target.map_name}}

  defp strike_in_place(%PlayerState{map_name: map_name, x: x, y: y} = caster, payload) do
    directive = %ForcedMovement{
      map_name: map_name,
      x: x,
      y: y,
      in_place: true,
      then: reveal_then_strike(payload)
    }

    {:ok, PlayerState.put_pending_forced_movement(caster, directive)}
  end

  defp strike_in_place(caster, payload) do
    end_hiding(caster)
    with :ok <- strike(caster, payload), do: {:ok, caster}
  end

  # A player's steps run in its session once the cast commits: Hiding ends
  # and its cell is touched before the strike, and a warp the landing fires
  # relocates the player without dropping them. A monster casts in its own
  # session, so it lands still hidden, ends Hiding and strikes from the new
  # cell within the cast, whatever the strike does.
  defp appear(%PlayerState{} = caster, {x, y}, payload) do
    {:ok, directive} = ForcedMovement.plan(caster, x, y, path: :none)
    directive = %{directive | then: reveal_then_strike(payload), run_steps_after_warp: true}
    {:ok, PlayerState.put_pending_forced_movement(caster, directive)}
  end

  defp appear(%MobState{} = caster, {x, y}, payload) do
    landed = MovementHandler.relocate(caster, x, y)
    end_hiding(landed)
    _ = strike(landed, payload)
    {:ok, landed}
  end

  defp reveal_then_strike(payload), do: [{:end_status, :sc_hiding}, {:call, __MODULE__, payload}]

  defp end_hiding(%MobState{instance_id: id}),
    do: StatusInterpreter.remove_status(:mob, id, :sc_hiding)

  defp strike(attacker, {:strike, target_ref, opts}) do
    case Combat.execute_skill_attack(attacker, target_ref, opts) do
      {:error, _reason} = error -> error
      _struck -> :ok
    end
  end
end
