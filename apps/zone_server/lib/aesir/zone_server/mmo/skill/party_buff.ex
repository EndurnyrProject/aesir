defmodule Aesir.ZoneServer.Mmo.Skill.PartyBuff do
  @moduledoc """
  Shares a self-cast status with eligible nearby party members.

  Status parameters, including duration, are supplied by the caster's skill and
  reused unchanged for every recipient.
  """

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.ItemManagement
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDefinition
  alias Aesir.ZoneServer.Mmo.Skill.Active
  alias Aesir.ZoneServer.Mmo.Skill.Caster
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Effect
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skills.Shared.PartySplash
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.Player.Stats, as: PlayerStats
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @hilt_binding_id 105

  @doc """
  Returns the caster-derived party-buff duration.

  Hilt Binding extends the duration by 10%. Fractional milliseconds are truncated.
  """
  @spec duration_for_caster(PlayerState.t(), non_neg_integer()) :: non_neg_integer()
  def duration_for_caster(caster, duration) do
    if PlayerStats.skill_level(caster.stats, @hilt_binding_id) > 0 do
      div(duration * 110, 100)
    else
      duration
    end
  end

  @doc """
  Starts `definition`'s status on the caster and eligible online party members
  within its splash radius, and shows the skill's effect on each recipient
  with that recipient's start result.

  `params` may carry `own:`, extra parameters for the caster's own application
  only (the self-cast flag and rate of Adrenaline Rush, Weapon Perfection and
  Power Thrust: `own: [val2: 1]`).

  `eligible?` gates every recipient, the caster included: a caster that fails
  it gets neither the status nor an effect, and its members are still buffed.
  Each recipient's start is independent and never fails the cast. A caster in
  a party skips itself and every member it cannot buff as a party member
  (`PartySplash.caster_included?/1`, `Targeting.cash_party_recipient?/2`).
  """
  @spec apply(PlayerState.t(), Definition.t(), pos_integer(), keyword(), (PlayerState.t() ->
                                                                            boolean())) :: :ok
  def apply(caster, definition, level, params, eligible? \\ fn _candidate -> true end) do
    {own, params} = Keyword.pop(params, :own, [])
    status = definition.status

    if PartySplash.caster_included?(caster) and eligible?.(caster) do
      outcome =
        StatusInterpreter.apply_status(
          :player,
          caster.character_id,
          status,
          Keyword.merge(params, own)
        )

      Effect.show(caster, :self, level, definition, outcome)
    end

    caster
    |> party_members()
    |> Enum.each(&apply_to_member(&1, caster, definition, level, params, eligible?))

    :ok
  end

  @doc """
  Whether `player` holds a weapon of one of `weapon_types` in either hand, so a
  dual-wielder qualifies through its left-hand weapon too.
  """
  @spec wields_any?(PlayerState.t(), [atom()]) :: boolean()
  def wields_any?(%PlayerState{stats: %{equipment: equipment}}, weapon_types) do
    PlayerStats.weapon_type(equipment) in weapon_types or
      left_weapon_type(equipment.left_hand) in weapon_types
  end

  defp left_weapon_type(nil), do: nil

  defp left_weapon_type(nameid) do
    case ItemManagement.get_item_by_id(nameid) do
      {:ok, %ItemDefinition{type: :weapon, subtype: subtype}} -> subtype
      _not_a_weapon -> nil
    end
  end

  @doc """
  Executes a cash-party skill without invoking an ordinary support skill.

  A player in a party uses cash fanout; solo players and other casters apply
  directly to the resolved recipient. Player-owned events are returned for
  selected reconciliation, even when an application makes no change.
  """
  @spec cast_cash(Active.caster(), Active.target(), pos_integer(), Definition.t()) ::
          {:ok, Active.caster()}
          | {:local_effects, PlayerState.t(), [Active.effect()]}
          | {:error, atom()}
  def cast_cash(caster, target, level, definition) do
    adapter = Caster.for(caster)

    params = [
      val1: level,
      duration: Definition.table_at_level(definition.duration, level),
      caster_id: adapter.id(caster),
      source_type: adapter.unit_type(caster)
    ]

    cash_cast(caster, target, definition, params)
  end

  defp cash_cast(%PlayerState{party_id: 0} = caster, _target, %{id: 693}, _params) do
    {:local_effects, caster, [{:player, {:status_events, []}}, {:player, {:skill_failed, 693}}]}
  end

  defp cash_cast(%PlayerState{party_id: party_id} = caster, _target, definition, params)
       when party_id != 0 do
    events = apply_cash(caster, definition, params)
    {:local_effects, caster, [{:player, {:status_events, events}}]}
  end

  defp cash_cast(caster, target, definition, params) do
    with {:ok, type, id} <- cash_target(caster, target) do
      own? = is_struct(caster, PlayerState) and type == :player and id == caster.character_id
      params = Keyword.put(params, :owner_refresh, if(own?, do: :defer, else: :notify))
      result = StatusInterpreter.apply_status_with_events(type, id, definition.status, params)
      cash_visual(caster, target, definition, params, result)
      events = if own?, do: cash_events(result), else: []

      case caster do
        %PlayerState{} ->
          {:local_effects, caster, [{:player, {:status_events, events}}]}

        _non_player ->
          {:ok, caster}
      end
    end
  end

  defp cash_target(caster, :self) do
    adapter = Caster.for(caster)
    {:ok, adapter.unit_type(caster), adapter.id(caster)}
  end

  defp cash_target(_caster, {:unit, {type, id}}) do
    case UnitRegistry.get_unit(type, id) do
      {:ok, _unit} -> {:ok, type, id}
      {:error, _reason} -> {:error, :target_not_found}
    end
  end

  defp cash_target(caster, {:unit, id}) when is_integer(id) do
    with {:ok, type} <- UnitRegistry.unit_type_for(id) do
      cash_target(caster, {:unit, {type, id}})
    end
  end

  defp cash_events({:ok, events}), do: events
  defp cash_events({:error, _reason, events}), do: events

  defp cash_visual(_caster, _target, _definition, _params, {:error, :target_dead, _events}),
    do: :ok

  defp cash_visual(caster, target, definition, params, result),
    do: Effect.show(caster, target, Keyword.fetch!(params, :val1), definition, result)

  @doc """
  Applies a cash-party skill's status to online, world-placed members, including
  the caster, and shows the skill's effect on each with its start result (the
  level is `params[:val1]`).

  Missing parties have no recipients. Every member passes the same square-range
  and targeting gates. Only the caster's committed events are returned for inline
  reconciliation; other recipients receive their normal owner notifications.
  The original skill invocation remains active throughout delivery.
  """
  @spec apply_cash(PlayerState.t(), Definition.t(), keyword()) ::
          [StatusInterpreter.status_event()]
  def apply_cash(caster, definition, params) do
    params = Keyword.merge(params, caster_id: caster.character_id, source_type: :player)

    with true <- Unit.living?(caster),
         {:ok, party} <- PartyManager.get(caster.party_id) do
      party
      |> PartyState.online_members()
      |> Enum.flat_map(&apply_cash_member(&1.char_id, caster, definition, params))
    else
      _no_recipients -> []
    end
  end

  defp apply_cash_member(id, caster, definition, params) do
    range = definition.splash_radius

    with {:ok, {_module, %PlayerState{pending_map_load: nil} = member, _pid}} <-
           UnitRegistry.get_unit(:player, id),
         true <- member.map_name == caster.map_name,
         true <-
           range == 0 or Geometry.in_tile_range?(caster.x, caster.y, member.x, member.y, range),
         true <- Targeting.cash_party_recipient?(caster, member) do
      own? = id == caster.character_id
      params = Keyword.put(params, :owner_refresh, if(own?, do: :defer, else: :notify))

      result = StatusInterpreter.apply_status_with_events(:player, id, definition.status, params)
      cash_visual(caster, {:unit, {:player, id}}, definition, params, result)
      if own?, do: cash_events(result), else: []
    else
      _ineligible -> []
    end
  end

  defp apply_to_member(%{char_id: id}, caster, definition, level, params, eligible?) do
    if nearby_and_eligible?(id, caster, definition.splash_radius, eligible?) do
      outcome = StatusInterpreter.apply_status(:player, id, definition.status, params)
      Effect.show(caster, {:unit, {:player, id}}, level, definition, outcome)
    end
  end

  defp party_members(%{party_id: 0}), do: []

  defp party_members(%{party_id: party_id, character_id: caster_id}) do
    case PartyManager.get(party_id) do
      {:ok, party} ->
        party
        |> PartyState.online_members()
        |> Enum.reject(&(&1.char_id == caster_id))

      {:error, _reason} ->
        []
    end
  end

  defp nearby_and_eligible?(char_id, caster, range, eligible?) do
    case UnitRegistry.get_unit(:player, char_id) do
      {:ok, {_module, %PlayerState{} = candidate, _pid}} ->
        candidate.map_name == caster.map_name and
          Unit.living?(candidate) and
          Targeting.cash_party_recipient?(caster, candidate) and
          Geometry.in_tile_range?(caster.x, caster.y, candidate.x, candidate.y, range) and
          eligible?.(candidate)

      {:error, :not_found} ->
        false
    end
  end
end
