defmodule Aesir.ZoneServer.Mmo.Skill.Performance.Snapshot do
  @moduledoc """
  Applies finite performances to a completion-time recipient snapshot and
  remembers completed performances.

  An ally song reaches the Homunculi and summoned monsters standing on the
  caster's side too, wherever their owner is.
  """

  require Logger

  alias Aesir.ZoneServer.Geometry
  alias Aesir.ZoneServer.Mmo.Combat
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Combat.CombatPermissions
  alias Aesir.ZoneServer.Mmo.Combat.OnHitEffects
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter, as: StatusInterpreter
  alias Aesir.ZoneServer.Party.Manager, as: PartyManager
  alias Aesir.ZoneServer.Party.State, as: PartyState
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  # A song reaching its targets as an additional effect is a long-range misc skill.
  @song_flag BattleFlags.build(:misc, :long, true)

  @type recipient :: PlayerState.t() | {atom(), integer()}
  @type eligibility :: (recipient() -> boolean())

  @doc "Applies a performance independently to each eligible completion-time recipient."
  @spec snapshot(
          PlayerState.t(),
          Definition.t(),
          pos_integer(),
          atom(),
          keyword(),
          keyword()
        ) :: {:ok, PlayerState.t()}
  def snapshot(caster, %Definition{} = definition, level, status_id, status_params, opts) do
    scope = Keyword.get(opts, :scope, :party)

    radius =
      Keyword.get_lazy(opts, :radius, fn ->
        if definition.splash_radius > 0,
          do: definition.splash_radius,
          else: Definition.range_at_level(definition, level)
      end)

    duration =
      Keyword.get_lazy(opts, :duration, fn ->
        Definition.table_at_level(definition.duration, level)
      end)

    eligible? = Keyword.get(opts, :eligible?, fn _recipient -> true end)
    direct? = Keyword.get(opts, :additional_effect, false)

    caster
    |> recipients(scope, radius)
    |> Enum.filter(eligible?)
    |> Enum.concat(companions(caster, scope, radius))
    |> Enum.each(fn recipient ->
      if direct?, do: OnHitEffects.direct(caster, recipient, @song_flag, definition.id)
      apply_status(recipient, caster.character_id, status_id, status_params, duration)
    end)

    {:ok, remember(caster, definition.id, level)}
  end

  @doc "Stores the skill id and level of a completed Encore-eligible performance."
  @spec remember(PlayerState.t(), integer(), pos_integer()) :: PlayerState.t()
  def remember(%PlayerState{} = caster, skill_id, level) when is_integer(level) and level > 0 do
    if Catalog.replayable?(skill_id) do
      %{caster | last_song: %{skill_id: skill_id, level: level}}
    else
      raise ArgumentError, "skill #{skill_id} is not replayable"
    end
  end

  defp recipients(%PlayerState{} = caster, :party, radius) do
    caster
    |> party_recipients(radius)
    |> then(fn party -> [caster | party] end)
    |> Enum.uniq_by(& &1.character_id)
    |> Enum.filter(&reachable?(caster, &1))
  end

  defp recipients(%PlayerState{} = caster, :players, radius) do
    nearby =
      caster.map_name
      |> SpatialIndex.get_players_in_area(
        caster.x - radius,
        caster.y - radius,
        caster.x + radius,
        caster.y + radius
      )
      |> Enum.flat_map(fn id ->
        case UnitRegistry.get_unit(:player, id) do
          {:ok, {_module, %PlayerState{} = player, _pid}} -> [player]
          _ -> []
        end
      end)

    [caster | nearby]
    |> Enum.uniq_by(& &1.character_id)
    |> Enum.filter(&reachable?(caster, &1))
  end

  defp recipients(%PlayerState{} = caster, :enemy, radius) do
    Combat.splash_targets(
      caster.map_name,
      {caster.x, caster.y},
      radius,
      caster.character_id
    )
  end

  defp companions(_caster, :enemy, _radius), do: []

  defp companions(%PlayerState{x: x, y: y} = caster, scope, radius) do
    sides = if scope == :party, do: [:party], else: [:party, :guild]

    caster.map_name
    |> SpatialIndex.units_in_area(x - radius, y - radius, x + radius, y + radius)
    |> Enum.filter(fn {type, id} ->
      with true <- type in [:homunculus, :mob],
           {:ok, {_module, state, _pid}} <- UnitRegistry.get_unit(type, id) do
        Unit.living?(state) and Targeting.on_side?(caster, state, sides)
      else
        _ -> false
      end
    end)
  end

  # An ally song's group ban still applies to every recipient, the caster included.
  defp reachable?(caster, player) do
    Unit.living?(player) and not Invincibility.active?(player) and
      not CombatPermissions.blocked?(
        {:player, caster.character_id},
        {:player, player.character_id}
      )
  end

  defp party_recipients(%PlayerState{party_id: party_id}, _radius) when party_id in [nil, 0],
    do: []

  defp party_recipients(%PlayerState{} = caster, radius) do
    with false <- Targeting.party_disabled?(caster.map_name),
         {:ok, party} <- PartyManager.get(caster.party_id) do
      party
      |> PartyState.online_members()
      |> Enum.flat_map(&resolve_nearby_member(&1.char_id, caster, radius))
    else
      _no_party -> []
    end
  end

  defp resolve_nearby_member(character_id, caster, radius) do
    case UnitRegistry.get_unit(:player, character_id) do
      {:ok, {_module, %PlayerState{} = member, _pid}} ->
        if member.map_name == caster.map_name and
             Geometry.in_tile_range?(caster.x, caster.y, member.x, member.y, radius) do
          [member]
        else
          []
        end

      {:error, :not_found} ->
        []
    end
  end

  defp apply_status(
         %PlayerState{character_id: target_id},
         caster_id,
         status_id,
         params,
         duration
       ),
       do: apply_status(:player, target_id, caster_id, status_id, params, duration)

  defp apply_status({unit_type, target_id}, caster_id, status_id, params, duration),
    do: apply_status(unit_type, target_id, caster_id, status_id, params, duration)

  defp apply_status(unit_type, target_id, caster_id, status_id, status_params, duration) do
    params =
      Keyword.merge(status_params,
        caster_id: caster_id,
        duration: duration,
        owner_refresh: :notify
      )

    case StatusInterpreter.apply_status(unit_type, target_id, status_id, params) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "Performance #{status_id} application to #{unit_type} #{target_id} failed: #{inspect(reason)}"
        )
    end
  end
end
