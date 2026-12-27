defmodule Aesir.ZoneServer.Mmo.Skills.Acolyte.AllResurrection do
  @moduledoc """
  Resurrection (`ALL_RESURRECTION`), reviving a player corpse or attacking a
  living undead enemy. A revived player comes back with 10/30/50/80 percent HP
  by level. A target counts as undead by race or by an undead defence element.

  In both modes, player-corpse revival is unavailable on siege ground while the
  separate living-undead attack remains available. On a versus map, a corpse
  holding negative versus points stays dead, with no effect and no failure.

  Renewal: cast times of 4.8/3.2/1.6/0 seconds with a fixed 1.2/0.8/0.4/0 on
  top, and an after-cast delay that grows with level. The instant-death roll
  leans on the target's missing health; a surviving target takes the caster's
  magic attack scaled to the skill level in percent.

  Pre-renewal: a single cast time of 6/4/2/0 seconds with no fixed component,
  the same after-cast delay ladder. The instant-death roll counts the skill level
  double over a narrower health span, and a surviving target takes a flat amount
  built from the caster's base level and INT that ignores magic attack entirely.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 54,
    name: :all_resurrection,
    display_name: "Resurrection",
    max_level: 4,
    target_type: :target_resurrection,
    damage_type: :no_damage,
    damage_kind: :magic,
    range: 9,
    element: :holy,
    cast_time: [renewal: [4_800, 3_200, 1_600, 0], pre_renewal: [6_000, 4_000, 2_000, 0]],
    fixed_cast_time: [renewal: [1_200, 800, 400, 0], pre_renewal: []],
    after_cast_delay: [0, 1_000, 2_000, 3_000],
    sp_cost: List.duplicate(60, 4),
    item_cost: [%{id: 717, amount: 1}]

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.RaceModifiers
  alias Aesir.ZoneServer.Mmo.Combat.TargetResolver
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.CombatTarget
  alias Aesir.ZoneServer.Mmo.Skills.Acolyte.AllResurrection.Damage
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.Woe.Rules
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @doc """
  Once the target is in range, a player's cast on a target that is neither
  undead nor dead is refused silently. A skill unit is neither.
  """
  @impl Active
  @spec after_range_check(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, atom()}
  def after_range_check(_caster, {:unit, target_id}, _level, _definition) do
    if CombatTarget.target?(target_id),
      do: {:error, :target_restricted},
      else: check_dead_or_undead(target_id)
  end

  def after_range_check(_caster, _target, _level, _definition), do: :ok

  defp check_dead_or_undead(target_id) do
    with {:ok, _target_pid, target_state, _unit_type} <- TargetResolver.resolve(target_id) do
      if Unit.living?(target_state) and not undead?(target_state),
        do: {:error, :target_restricted},
        else: :ok
    end
  end

  @doc """
  A player's cast checks its target once, in range (`after_range_check/4`); a
  target revived meanwhile ends the paid use without effect. Other casters
  accept only a player corpse or a living undead target.
  """
  @impl Active
  @spec validate(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, atom()}
  def validate(%PlayerState{}, _target, _level, _definition), do: :ok

  def validate(_caster, {:unit, target_id}, _level, _definition) do
    with {:ok, _target_pid, target_state, unit_type} <- TargetResolver.resolve(target_id) do
      cond do
        unit_type == :player and Unit.corpse?(target_state) ->
          :ok

        Unit.living?(target_state) and undead?(target_state) ->
          :ok

        true ->
          {:error, :invalid_target}
      end
    end
  end

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()}
          | {:ok, PlayerState.t(), :no_consume}
          | {:failed, PlayerState.t(), atom()}
          | {:failed, PlayerState.t(), atom(), :spare_items}
          | {:error, atom()}
  def cast(%{character_id: caster_id} = caster, {:unit, target_id}, level, definition) do
    with {:ok, target_pid, target_state, unit_type} <- TargetResolver.resolve(target_id) do
      case target_kind(unit_type, target_state) do
        :corpse -> revive_corpse(caster, caster_id, target_pid, target_state, level, definition)
        :undead -> strike_undead(caster, target_id, target_state, level, definition)
        :invalid -> {:ok, caster}
      end
    end
  end

  # An undead target is classified before a corpse: an undead player corpse is
  # struck, never revived.
  defp target_kind(unit_type, target_state) do
    cond do
      undead?(target_state) -> :undead
      unit_type == :player and Unit.corpse?(target_state) -> :corpse
      true -> :invalid
    end
  end

  # A corpse on siege ground is refused after the requirement is paid, with the
  # failure shown. A corpse the caster revived during the cast ends the use with
  # no effect and no failure.
  defp revive_corpse(
         caster,
         caster_id,
         target_pid,
         %{map_name: map_name} = target_state,
         level,
         definition
       ) do
    cond do
      Rules.ground?(map_name) ->
        {:failed, caster, :invalid_target}

      StatusStorage.has_status?(:player, target_state.character_id, :sc_hellpower) ->
        show_resurrection(caster, target_state, level, definition)

      versus_revive_barred?(target_state) ->
        {:ok, caster}

      true ->
        case PlayerSession.resurrect(target_pid, caster_id, hp_percent(level)) do
          :ok -> show_resurrection(caster, target_state, level, definition)
          {:error, :stale_target} -> {:ok, caster}
          {:error, _reason} = error -> error
        end
    end
  end

  @doc """
  Whether a player corpse stays dead because it holds negative versus points
  on a versus map. Such a corpse is skipped silently: no revive, no effect.
  """
  @spec versus_revive_barred?(PlayerState.t()) :: boolean()
  def versus_revive_barred?(%PlayerState{map_name: map_name, pvp_point: points}),
    do: points < 0 and MapFlags.get(map_name, :pvp)

  defp show_resurrection(caster, target_state, level, definition) do
    Effect.show(caster, {:unit, {:player, target_state.character_id}}, level, definition)
    {:ok, caster}
  end

  # A dead enemy undead ends the use with no effect, no failure and the
  # gemstone spared.
  defp strike_undead(caster, target_id, target_state, level, definition) do
    cond do
      not offensive?(caster, target_state) ->
        {:failed, caster, :invalid_target, :spare_items}

      not Unit.living?(target_state) ->
        {:ok, caster, :no_consume}

      true ->
        with {:ok, _ref} <- attack_undead(caster, target_id, target_state, level, definition) do
          {:ok, caster}
        end
    end
  end

  # Only an enemy undead may be attacked, under the map's versus rules. The
  # reference refuses the offensive conversion on every other undead target with
  # a failure that keeps the requirement paid and spares the gemstone.
  defp offensive?(caster, target_state) do
    Targeting.validate_enemy_relation_allow_dead(
      caster.__struct__.to_combatant(caster),
      target_state.__struct__.to_combatant(target_state)
    ) == :ok
  end

  defp hp_percent(level), do: Enum.at([10, 30, 50, 80], level - 1)

  defp attack_undead(caster, target_id, target_state, level, definition) do
    caster_stats = PlayerState.get_stats(caster)
    target_stats = target_state.__struct__.get_stats(target_state)
    mode = GameMode.mode()

    if instant_kill?(mode, target_state, caster_stats, target_stats, level) do
      Combat.execute_magic_attack(caster, target_id,
        skill_id: definition.id,
        skill_level: level,
        skill_ratio: 0,
        bonus_matk: target_stats.hp,
        element: definition.element,
        skip_range: true
      )
    else
      hit =
        Damage.undead_hit(mode, %{
          level: level,
          base_level: caster_stats.base_level,
          int: caster_stats.int
        })

      Combat.execute_magic_attack(
        caster,
        target_id,
        Keyword.merge(
          [
            skill_id: definition.id,
            skill_level: level,
            element: definition.element,
            skip_range: true
          ],
          hit
        )
      )
    end
  end

  defp instant_kill?(mode, target_state, caster_stats, target_stats, level) do
    combatant = target_state.__struct__.to_combatant(target_state)

    :rand.uniform(1_000) - 1 < instant_kill_score(mode, caster_stats, target_stats, level) and
      not combatant.status_immune
  end

  @doc false
  @spec instant_kill_score(GameMode.t(), map(), map(), pos_integer()) :: non_neg_integer()
  def instant_kill_score(mode, caster_stats, target_stats, level) do
    Damage.instant_kill_score(mode, %{
      level: level,
      luk: caster_stats.luk,
      int: caster_stats.int,
      base_level: caster_stats.base_level,
      target_hp: target_stats.hp,
      target_max_hp: target_stats.max_hp
    })
  end

  defp undead?(target_state) do
    RaceModifiers.undead_target?(target_state.__struct__.to_combatant(target_state))
  end
end
