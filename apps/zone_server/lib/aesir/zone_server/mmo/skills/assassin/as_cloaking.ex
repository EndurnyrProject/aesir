defmodule Aesir.ZoneServer.Mmo.Skills.Assassin.AsCloaking do
  @moduledoc """
  Cloaking (AS_CLOAKING). A self toggle for 15 SP that hides the caster, doubles
  CRIT, drains 1 SP every 0.5 to 9 s by level, and below level 3 needs an impassable
  neighbouring cell; movement is heavily slowed below level 3 and mildly slowed
  (30% minus 3% per level) from level 3 up. A player's cloak lasts until a drain
  fails or something ends it; a monster's lasts 10 s.

  Renewal and pre-renewal agree.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 135,
    name: :as_cloaking,
    shows_own_effect: true,
    effect_level: :unleveled,
    requires: [],
    status: :sc_cloaking,
    toggleable: true,
    display_name: "Cloaking",
    max_level: 10,
    target_type: :self,
    damage_type: :no_damage,
    sp_cost: List.duplicate(15, 10)

  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @behaviour Active

  @drain_intervals [500 | Enum.to_list(1_000..9_000//1_000)]

  @doc """
  Below level 3 the cloak starts only beside an impassable cell; ending an
  active cloak skips this check.
  """
  @impl Active
  @spec begin_attempt(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()} | {:error, :impassable_neighbor_required}
  def begin_attempt(%PlayerState{} = caster, _target, level, _definition) when level in 1..2 do
    if MapCache.adjacent_impassable?(caster.map_name, caster.x, caster.y),
      do: {:ok, caster},
      else: {:error, :impassable_neighbor_required}
  end

  def begin_attempt(caster, _target, _level, _definition), do: {:ok, caster}

  @impl Active
  @spec validate(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          :ok | {:error, atom()}
  def validate(%PlayerState{}, :self, _level, _definition), do: :ok
  def validate(%MobState{}, :self, _level, _definition), do: :ok

  def validate(%MobState{instance_id: caster_id}, {:unit, caster_id}, _level, _definition),
    do: :ok

  def validate(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  @impl Active
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:error, atom()}
  def cast(%PlayerState{character_id: caster_id} = caster, :self, level, definition) do
    adjacent? = MapCache.adjacent_impassable?(caster.map_name, caster.x, caster.y)

    case StatusInterpreter.toggle_status(:player, caster_id, :sc_cloaking,
           val1: level,
           tick: Enum.at(@drain_intervals, level - 1),
           duration: :infinite,
           caster_id: caster_id,
           source_type: :player,
           state: %{adjacent_impassable?: adjacent?}
         ) do
      {:ok, :applied} ->
        Effect.show(caster, :self, level, definition)
        {:ok, caster |> PlayerState.stop_walking() |> PlayerState.clear_combat_intent()}

      {:ok, :removed} ->
        Effect.show(caster, :self, level, definition)
        {:ok, caster}

      # The reference reports the refusal from inside the implementation, after
      # the requirement is paid.
      {:error, reason} ->
        {:failed, caster, reason}
    end
  end

  def cast(%PlayerState{character_id: caster_id} = caster, {:unit, caster_id}, level, definition),
    do: cast(caster, :self, level, definition)

  def cast(_caster, _target, _level, _definition), do: {:error, :invalid_target}

  @doc "A monster's recast ends its running cloak; its cloak lasts 10 s."
  @impl Active
  @spec mob_cast(MobState.t(), term(), pos_integer(), Definition.t(), map()) ::
          :ok | {:error, atom()}
  def mob_cast(%MobState{instance_id: caster_id} = caster, _target, level, definition, _row) do
    case StatusInterpreter.toggle_status(:mob, caster_id, :sc_cloaking,
           val1: level,
           caster_id: caster_id,
           source_type: :mob,
           duration: 10_000,
           state: %{adjacent_impassable?: false}
         ) do
      {:ok, _toggled} -> Effect.show(caster, :self, level, definition)
      {:error, _reason} = error -> error
    end
  end
end
