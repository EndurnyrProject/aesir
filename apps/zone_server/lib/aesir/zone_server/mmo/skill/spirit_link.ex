defmodule Aesir.ZoneServer.Mmo.Skill.SpiritLink do
  @moduledoc "Shared definitions and cast steps for the Soul Linker's spirit links."

  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.CastConditions
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Ref

  @esma_ready_duration 3_000

  @doc "Defines a spirit link with the common costs, timing and cast behavior."
  defmacro __using__(opts) do
    defaults = [
      requires: [],
      status: :sc_spirit,
      max_level: 5,
      target_type: :target_ally,
      damage_kind: :magic,
      no_target_self: true,
      range: 9,
      sp_cost: [460, 360, 260, 160, 60],
      duration: [150_000, 200_000, 250_000, 300_000, 350_000],
      cast_time: [renewal: [], pre_renewal: List.duplicate(1_000, 5)],
      fixed_cast_time: [renewal: List.duplicate(1_000, 5), pre_renewal: []],
      after_cast_delay: [renewal: [], pre_renewal: List.duplicate(500, 5)]
    ]

    quote do
      use Aesir.ZoneServer.Mmo.Skill, unquote(Keyword.merge(defaults, opts))

      @behaviour Active

      @impl Active
      defdelegate cast(caster, target, level, definition),
        to: Aesir.ZoneServer.Mmo.Skill.SpiritLink,
        as: :cast_and_grant

      defoverridable cast: 4

      @impl Active
      def cast_at_skill_unit(caster, {:unit, cell_id}, level, definition),
        do: cast(caster, {:unit, {:skill_unit, cell_id}}, level, definition)
    end
  end

  @doc "Applies the link and shows its effect on success, without opening the Esma window yet."
  @spec cast(PlayerState.t(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, PlayerState.t()} | {:failed, PlayerState.t(), :skill_failed}
  def cast(%PlayerState{} = caster, target, level, definition) do
    case apply_link(caster, target, level, definition) do
      :ok -> {:ok, caster}
      {:error, _reason} -> {:failed, caster, :skill_failed}
    end
  end

  @doc "Opens the caster's three-second Esma window at the granting skill's level."
  @spec grant_esma_ready(PlayerState.t(), pos_integer()) :: :ok
  def grant_esma_ready(%PlayerState{character_id: caster_id}, level),
    do: start_esma_ready({:player, caster_id}, level)

  @doc "Applies a link, shows its effect and grants Esma Ready to its caster on success."
  @spec cast_and_grant(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()}
          | {:failed, PlayerState.t(), :skill_failed}
          | {:error, :skill_failed}
  def cast_and_grant(%PlayerState{} = caster, target, level, definition) do
    with {:ok, caster} <- cast(caster, target, level, definition) do
      grant_esma_ready(caster, level)
      {:ok, caster}
    end
  end

  def cast_and_grant(caster, target, level, definition) do
    case apply_link(caster, target, level, definition) do
      :ok ->
        caster |> CastConditions.caster_ref() |> start_esma_ready(level)
        {:ok, caster}

      {:error, _reason} ->
        {:error, :skill_failed}
    end
  end

  defp apply_link(caster, target, level, definition) do
    {source_type, caster_id} = CastConditions.caster_ref(caster)
    {type, id} = Active.target_unit_ref(caster, target)

    params = [
      val1: level,
      val2: definition.id,
      caster_id: caster_id,
      source_type: source_type,
      duration: Definition.table_at_level(definition.duration, level)
    ]

    with :ok <- StatusInterpreter.apply_status(type, id, :sc_spirit, params) do
      Effect.show(caster, target, level, definition)
    end
  end

  @spec start_esma_ready(Ref.t(), pos_integer()) :: :ok
  defp start_esma_ready({type, id}, level) do
    StatusInterpreter.apply_status(type, id, :sc_sma,
      val1: level,
      caster_id: id,
      duration: @esma_ready_duration
    )

    :ok
  end
end
