defmodule Aesir.ZoneServer.Mmo.Skills.Bard.BdAdaptation do
  @moduledoc """
  Adaptation to Circumstances (BD_ADAPTATION). Lets the performer leave a song
  early.

  Renewal: requires 10 SP (spends none), a 0.3 s delay, a 5-minute cooldown, and a
  5-minute status that discounts song SP by 20%. Pre-renewal: requires 1 SP with no
  delay or cooldown and spends no SP. It is available only while performing
  and ends the field immediately; recipients retain their 20-second linger.
  """
  use Aesir.ZoneServer.Mmo.Skill,
    id: 304,
    name: :bd_adaptation,
    shows_own_effect: true,
    status: :sc_adaptation,
    display_name: "Adaptation to Circumstances",
    max_level: 1,
    target_type: :self,
    damage_type: :no_damage,
    range: 0,
    sp_cost: [renewal: [10], pre_renewal: [1]],
    duration: [300_000],
    duration2: [renewal: [0], pre_renewal: [5000]],
    cast_time: [0],
    fixed_cast_time: [0],
    after_cast_delay: [renewal: [300], pre_renewal: []],
    cooldown: [renewal: [300_000], pre_renewal: []],
    damage_kind: :none

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Cost
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Mmo.StatusStorage

  @behaviour Active

  @impl Active
  def dynamic_cost(game_state, _target, level, definition) do
    game_state
    |> Cost.from_definition(definition, level, sp: 0)
    |> Map.put(:sp_requirement, hd(definition.sp_cost))
  end

  @doc """
  Pre-renewal starts the cast only while performing, with the generic failure
  otherwise; renewal has no such condition.
  """
  @impl Active
  @spec begin_attempt(Active.caster(), Active.target(), pos_integer(), term()) ::
          {:ok, Active.caster()} | {:error, :not_performing}
  def begin_attempt(%{character_id: id} = caster, :self, _level, _definition) do
    case GameMode.mode() do
      :renewal ->
        {:ok, caster}

      :pre_renewal ->
        if StatusStorage.has_status?(:player, id, :sc_dancing),
          do: {:ok, caster},
          else: {:error, :not_performing}
    end
  end

  @impl Active
  def cast(%{character_id: caster_id} = caster, :self, level, definition) do
    case GameMode.mode() do
      :renewal ->
        result =
          StatusInterpreter.apply_status(:player, caster_id, :sc_adaptation,
            caster_id: caster_id,
            duration: Definition.table_at_level(definition.duration, level),
            owner_refresh: :defer
          )

        :ok = Effect.show(caster, :self, level, definition, result)
        {:ok, caster}

      :pre_renewal ->
        if StatusStorage.has_status?(:player, caster_id, :sc_dancing) do
          :ok = Effect.show(caster, :self, level, definition)

          :ok =
            StatusInterpreter.remove_status(:player, caster_id, :sc_dancing,
              owner_refresh: :defer
            )
        end

        {:ok, caster}
    end
  end
end
