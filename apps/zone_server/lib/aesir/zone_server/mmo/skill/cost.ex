defmodule Aesir.ZoneServer.Mmo.Skill.Cost do
  @moduledoc """
  Resolves, validates, and applies the owner-local resources for one skill cast.

  The SP cost runs the requirement recipe in order, each step truncating: the
  raw base (halved by Encore) is scaled by the global SP rate (status, Mana
  Recharge and equipment shares, floored at 0), the skill's flat equipment
  reduction comes off (the result may go negative), the skill's own equipment
  rate scales it (positive is cheaper) with the result capped to `0..32_767`,
  then renewal Adaptation cuts a song (a performance) by a fifth and renewal
  Nibelungen's SP outcome cuts the rest by 30%.
  """

  use TypedStruct

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.StatusEffect.Effects.Nibelungen
  alias Aesir.ZoneServer.Mmo.StatusEffect.ModifierCalculator
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.SpiritSpheres

  @typedoc """
  A resolved cost. `spheres_old` is the sphere count a skill's cast-begin
  requirement check records for its own damage (`nil` records nothing).
  """
  typedstruct do
    field :hp, non_neg_integer(), default: 0
    field :sp_requirement, non_neg_integer() | nil, default: nil
    field :sp, non_neg_integer(), default: 0
    field :spheres, non_neg_integer(), default: 0
    field :spheres_old, non_neg_integer() | nil, default: nil
  end

  defmodule Commitment do
    @moduledoc false

    use TypedStruct

    typedstruct enforce: true do
      field :hp, non_neg_integer()
      field :sp, non_neg_integer()
      field :spheres, SpiritSpheres.t()
      field :write_spheres?, boolean()
    end
  end

  @type resource_error ::
          :insufficient_hp | :insufficient_sp | :insufficient_spirit_spheres | :invalid_cost

  @doc "Resolves costs, adding a percentage of current HP for positive rates or max HP for negative rates."
  @spec from_definition(PlayerState.t(), Definition.t(), pos_integer(), sp: non_neg_integer()) ::
          t()
  def from_definition(game_state, definition, level, opts \\ []) do
    sp =
      Keyword.get(
        opts,
        :sp,
        level_cost(definition.sp_cost, level, game_state.stats.current_state.sp)
      )

    %__MODULE__{
      hp: level_cost(definition.hp_cost, level, 0) + hp_rate_cost(game_state, definition, level),
      sp_requirement: sp,
      sp: sp,
      spheres: level_cost(definition.sphere_cost, level, available_spheres(game_state))
    }
  end

  @doc "Resolves ordinary SP modifiers from the definition's raw base cost."
  @spec resolve_sp(PlayerState.t(), Definition.t(), pos_integer()) :: non_neg_integer()
  def resolve_sp(game_state, definition, level),
    do: resolve_sp(game_state, definition, level, nil)

  @doc "Resolves ordinary SP modifiers from an optional replacement raw base cost."
  @spec resolve_sp(PlayerState.t(), Definition.t(), pos_integer(), non_neg_integer() | nil) ::
          non_neg_integer()
  def resolve_sp(game_state, definition, level, nil) do
    case Definition.requirement_at_level(definition.sp_cost, level) do
      :all -> game_state.stats.current_state.sp
      base -> reduce_sp(game_state, definition, base)
    end
  end

  def resolve_sp(game_state, definition, _level, raw_base),
    do: reduce_sp(game_state, definition, raw_base)

  @spec validate_resolved(term()) :: {:ok, t()} | {:error, :invalid_cost}
  def validate_resolved(%__MODULE__{sp_requirement: nil, sp: sp} = cost)
      when is_integer(sp) and sp >= 0,
      do: validate_resolved(%{cost | sp_requirement: sp})

  def validate_resolved(
        %__MODULE__{hp: hp, sp_requirement: requirement, sp: sp, spheres: spheres} = cost
      )
      when is_integer(hp) and hp >= 0 and is_integer(requirement) and requirement >= 0 and
             is_integer(sp) and sp >= 0 and is_integer(spheres) and spheres >= 0,
      do: {:ok, cost}

  def validate_resolved(_cost), do: {:error, :invalid_cost}

  @spec validate(PlayerState.t(), t()) :: :ok | {:error, resource_error()}
  def validate(game_state, %__MODULE__{} = cost) do
    with {:ok, cost} <- validate_resolved(cost) do
      validate_resources(game_state, cost)
    end
  end

  defp validate_resources(game_state, cost) do
    with :ok <- check_hp(game_state, cost),
         :ok <- check_sp(game_state, cost) do
      check_spheres(game_state, cost)
    end
  end

  @doc "Fails a resolved cost whose HP charge would leave the caster at or below zero."
  @spec check_hp(PlayerState.t(), t()) :: :ok | {:error, :insufficient_hp}
  def check_hp(game_state, %__MODULE__{hp: hp}) do
    if hp > 0 and Map.get(game_state.stats.current_state, :hp, 0) <= hp,
      do: {:error, :insufficient_hp},
      else: :ok
  end

  @doc "Checks the SP needed to start a cast, which can differ from what it spends."
  @spec check_requirement(PlayerState.t(), t()) :: :ok | {:error, :insufficient_sp}
  def check_requirement(game_state, %__MODULE__{sp_requirement: requirement, sp: sp}) do
    if Map.get(game_state.stats.current_state, :sp, 0) < (requirement || sp),
      do: {:error, :insufficient_sp},
      else: :ok
  end

  @doc "Fails a resolved cost whose SP requirement or charge exceeds the caster's SP."
  @spec check_sp(PlayerState.t(), t()) :: :ok | {:error, :insufficient_sp}
  def check_sp(game_state, %__MODULE__{sp_requirement: requirement, sp: sp}) do
    if Map.get(game_state.stats.current_state, :sp, 0) < max(requirement, sp),
      do: {:error, :insufficient_sp},
      else: :ok
  end

  @doc "Fails a resolved cost needing more spirit spheres than the caster holds."
  @spec check_spheres(PlayerState.t(), t()) :: :ok | {:error, :insufficient_spirit_spheres}
  def check_spheres(game_state, %__MODULE__{spheres: spheres}) do
    if available_spheres(game_state) < spheres,
      do: {:error, :insufficient_spirit_spheres},
      else: :ok
  end

  @spec prepare(PlayerState.t(), t()) :: {:ok, Commitment.t()} | {:error, resource_error()}
  def prepare(game_state, cost) do
    with {:ok, cost} <- validate_resolved(cost),
         :ok <- validate(game_state, cost),
         {:ok, spheres} <- consume_spheres(spheres(game_state), cost.spheres) do
      {:ok,
       %Commitment{
         hp: cost.hp,
         sp: cost.sp,
         spheres: spheres,
         write_spheres?: cost.spheres > 0
       }}
    end
  end

  @doc """
  Prepares a commitment that spends what the caster has rather than failing:
  HP, SP and spheres are each capped at the current amount. The restricted
  entries that consume a requirement without a prior affordability check (an
  equipment proc) use it; an HP charge reaching current HP is lethal and left
  to the owner.
  """
  @spec prepare_clamped(PlayerState.t(), t()) :: Commitment.t()
  def prepare_clamped(game_state, %__MODULE__{} = cost) do
    current = game_state.stats.current_state
    held = spheres(game_state)
    count = min(cost.spheres, SpiritSpheres.count(held))
    {:ok, spheres} = consume_spheres(held, count)

    %Commitment{
      hp: min(cost.hp, Map.get(current, :hp, 0)),
      sp: min(cost.sp, Map.get(current, :sp, 0)),
      spheres: spheres,
      write_spheres?: count > 0
    }
  end

  @spec apply_commitment(PlayerState.t(), Commitment.t()) :: PlayerState.t()
  def apply_commitment(game_state, %Commitment{} = commitment) do
    current_state =
      game_state.stats.current_state
      |> deduct(:hp, commitment.hp)
      |> deduct(:sp, commitment.sp)

    stats = %{game_state.stats | current_state: current_state}
    game_state = %{game_state | stats: stats}

    if commitment.write_spheres? do
      Map.put(game_state, :spirit_spheres, commitment.spheres)
    else
      game_state
    end
  end

  @sp_cap 32_767

  defp reduce_sp(game_state, %Definition{id: skill_id} = definition, base) do
    global_rate =
      100 + merged_modifier(game_state.character_id, :sp_cost_rate) +
        passive_sp_cost_rate(game_state) + equipment_modifier(game_state, :sp_cost_rate)

    skill_rate = 100 - equipment_modifier(game_state, {:skill_use_sp_rate, skill_id})

    sp =
      (div(base * max(global_rate, 0), 100) -
         equipment_modifier(game_state, {:skill_use_sp, skill_id}))
      |> Kernel.*(skill_rate)
      |> div(100)
      |> min(@sp_cap)
      |> max(0)

    sp = adaptation_sp(game_state, definition, sp)
    nibelungen = StatusStorage.get_status(:player, game_state.character_id, :sc_nibelungen)

    Nibelungen.reduce_sp_cost(sp, nibelungen)
  end

  # Adaptation discounts the source's songs, which are exactly the performances.
  defp adaptation_sp(game_state, %Definition{id: skill_id}, sp) do
    if GameMode.mode() == :renewal and Catalog.performance?(skill_id) and
         StatusStorage.has_status?(:player, game_state.character_id, :sc_adaptation),
       do: sp - div(sp * 20, 100),
       else: sp
  end

  # Precomputed into `modifiers.passive` at stat calculation, like max SP rate.
  defp passive_sp_cost_rate(%{stats: %{modifiers: %{passive: passive}}}) when is_map(passive),
    do: Map.get(passive, :sp_cost_rate, 0)

  defp passive_sp_cost_rate(_game_state), do: 0

  defp merged_modifier(character_id, key) do
    :player
    |> ModifierCalculator.get_all_modifiers(character_id)
    |> Map.get(key, 0)
  end

  defp equipment_modifier(game_state, key) do
    case Map.get(game_state, :stats) do
      nil ->
        0

      stats ->
        stats
        |> Map.get(:modifiers, %{})
        |> Map.get(:equipment, %{})
        |> Map.get(key, 0)
    end
  end

  defp hp_rate_cost(game_state, definition, level) do
    case Definition.requirement_at_level(definition.hp_cost_rate, level) do
      0 -> 0
      rate when rate < 0 -> div(game_state.stats.derived_stats.max_hp * -rate, 100)
      rate -> div(game_state.stats.current_state.hp * rate, 100)
    end
  end

  defp level_cost(costs, level, all) do
    case Definition.requirement_at_level(costs, level) do
      :all -> all
      cost -> cost
    end
  end

  defp available_spheres(game_state) do
    game_state
    |> spheres()
    |> SpiritSpheres.count()
  end

  defp spheres(game_state), do: Map.get(game_state, :spirit_spheres, SpiritSpheres.new())

  defp consume_spheres(spheres, 0), do: {:ok, spheres}

  defp consume_spheres(spheres, count) do
    case SpiritSpheres.consume(spheres, count) do
      {:ok, updated, _entries} -> {:ok, updated}
      {:error, :insufficient} -> {:error, :insufficient_spirit_spheres}
    end
  end

  defp deduct(current, _resource, 0), do: current
  defp deduct(current, resource, cost), do: Map.update!(current, resource, &(&1 - cost))
end
