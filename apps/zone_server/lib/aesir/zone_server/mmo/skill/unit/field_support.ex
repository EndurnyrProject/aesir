defmodule Aesir.ZoneServer.Mmo.Skill.Unit.FieldSupport do
  @moduledoc """
  The status a ground field grants to the units standing in it, driven by the
  field's unit events and run inside `Skill.Unit.Manager`.

  A field describes its status through the handler's `field_support/1`
  (`status_type`, `params`, `target?`, optional `linger_ms`, `grants?` and
  `on_place`). `target?/2` is the unit's target check: the handler's predicate
  on a unit that is not an invincible player; a performer is a target like
  anyone else, the performer rules live here. The events:

    * `onplace/2` - a target entering a cell, standing on a cell being placed,
      or standing where a song cell arrives: the status starts only when the
      unit lacks it, for the group's whole lifetime (a solo song or dance adds
      one unit pass so the field is gone before the status). A dissonant song
      cell never grants; it ends the song as a step off would. The handler's
      `on_place` runs first (Hermode strips its allies' buffs on every
      placement). A solo performer is never placed on its own song; an
      ensemble's caster counts as placed but gets nothing, its partner is
      placed like any ally. A performer holding the Bard and Dancer link is
      placed on its own field like anyone else.
    * `onout/2` - a target leaving a cell: `:left` when the step remembers the
      field, `:performing` for a solo performer without the link (its own song
      never ends on it, even one it still holds from a link since lost).
    * `onleft/2` - a unit that left the field entirely: Quagmire lets monsters
      keep it; a solo song or dance restarts a player's status once as the
      skill's linger (`val4` marks it, re-entry never refreshes it) and ends it
      on anyone else; an ensemble ends a performer's own performing lock and,
      Lullaby aside, the status; every other field ends the status.
    * `renew_song/2` - a solo song or dance status that ran out on a unit still
      standing in that song: it lasts the group's whole lifetime once more. The
      only one run by the status clock instead, from storage alone.
    * `dissonance_step/2` - a unit stepping on or off a dissonant song cell:
      the song leaves it there and then (no target check).
    * `leave/3` - a unit removed from play: a target runs the handler's
      `on_out`, then `onleft`; a non-target ensemble performer runs `onleft`.
    * `out/3` - cells vanishing under their occupants (deletion, a cell lost,
      a song moving on): a target runs `on_out` and, unless `onout` says
      `:performing`, `onleft`; a non-target still gets `onleft` from a solo
      song or dance, or from its own ensemble.

  The linger restarts the held entry only while it is still the one that was
  read, so a status ended or dispelled meanwhile stays ended.

  A renewal races the unit leaving the song. It too replaces only the entry it
  read, so it loses to a linger that began meanwhile. An entry already lingering
  gives a leave nothing to write, so the renewal looks again after its own write
  and leaves the song itself if the unit is gone, or its cell is. `out/3` marks
  the cells it empties (`Group.vacating`) before their occupants leave, so the
  second look also sees a song that let them go but is still stored.
  """

  require Logger

  alias Aesir.Commons.GameMode
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Performance.Overlap
  alias Aesir.ZoneServer.Mmo.Skill.Targeting
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Mmo.StatusEffect.Interpreter
  alias Aesir.ZoneServer.Mmo.StatusEntry
  alias Aesir.ZoneServer.Mmo.StatusStorage
  alias Aesir.ZoneServer.Mmo.StatusTickManager
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.SpatialIndex
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @type mover :: {atom(), integer()}
  @type spec :: %{
          optional(:linger_ms) => non_neg_integer(),
          optional(:grants?) => (mover() -> boolean()),
          optional(:on_place) => (mover() -> :ok),
          status_type: atom(),
          params: keyword() | map() | (atom(), integer() -> keyword() | map()),
          target?: (mover() -> boolean())
        }

  @lullaby 306
  @hermode 488

  @doc "The field's status description, when its handler grants one."
  @spec spec(Group.t()) :: {:ok, spec()} | :error
  def spec(%Group{} = group) do
    with {:ok, module} <- handler_for(group),
         true <- function_exported?(module, :field_support, 1) do
      case module.field_support(group) do
        %{status_type: nil} -> :error
        spec -> {:ok, %{status_type: _, params: _, target?: _} = spec}
      end
    else
      _ -> :error
    end
  end

  @doc """
  Whether the field's unit events reach `mover` (the unit's target check): never
  an invincible player nor a unit its placer may not act on
  (`Targeting.unit_permitted?/2`), and only the handler's targets when it grants
  a status.
  """
  @spec target?(Group.t(), mover()) :: boolean()
  def target?(%Group{} = group, mover) do
    not Invincibility.active?(mover) and Targeting.unit_permitted?(group, mover) and
      case spec(group) do
        {:ok, spec} -> spec.target?.(mover)
        :error -> true
      end
  end

  @doc """
  Places a target on one of the field's cells. Returns `:placed` when the
  event ran to its end (the status started, was already held, or the ensemble
  caster was counted) and `:skipped` when the cell refused it (dissonance, a
  Basilica cell, hiding, an unlinked solo performer on its own song).
  """
  @spec onplace(Group.t(), mover(), [non_neg_integer()]) :: :placed | :skipped
  def onplace(%Group{} = group, mover, except \\ []) do
    case spec(group) do
      {:ok, spec} ->
        cond do
          not living?(mover) ->
            :skipped

          dissonant_cell?(group, mover, except) ->
            group |> songs_at(mover) |> Enum.each(&dissonance_step(&1, mover))
            :skipped

          not Targeting.placement_reaches?(group.skill_id, mover) or not grants?(spec, mover) ->
            :skipped

          true ->
            on_place(spec, mover)
            grant(group, spec, mover)
        end

      :error ->
        :placed
    end
  end

  defp grant(group, spec, {unit_type, unit_id} = mover) do
    case {kind(group), excluded_performer?(group, mover)} do
      {:solo, true} ->
        :skipped

      {:ensemble, true} ->
        :placed

      _ ->
        if not StatusStorage.has_status?(unit_type, unit_id, spec.status_type),
          do: start(group, spec, mover)

        :placed
    end
  end

  @doc """
  A target leaving one of the field's cells: `:performing` for an unlinked
  solo performer on its own song (nothing follows), `:left` otherwise.
  """
  @spec onout(Group.t(), mover()) :: :left | :performing
  def onout(%Group{} = group, mover) do
    if kind(group) == :solo and excluded_performer?(group, mover),
      do: :performing,
      else: :left
  end

  @doc """
  A unit stepping on or off a dissonant cell of this song or dance leaves it
  there and then, whether or not the cell targets it; an unlinked performer's
  own song never ends on it.
  """
  @spec dissonance_step(Group.t(), mover()) :: :ok
  def dissonance_step(%Group{} = group, mover) do
    if onout(group, mover) == :left, do: onleft(group, mover)
    :ok
  end

  @doc "Whether `cell` of this song or dance is dissonant."
  @spec dissonant?(Group.t(), Group.cell()) :: boolean()
  def dissonant?(%Group{} = group, cell), do: Overlap.dissonant?(group, cell)

  @doc """
  Whether `mover` performs this ensemble (its caster or a partner) without
  being one of its targets, the one case a non-target still leaves a field.
  """
  @spec ensemble_performer?(Group.t(), mover()) :: boolean()
  def ensemble_performer?(%Group{} = group, mover),
    do: kind(group) == :ensemble and performer?(group, mover)

  @doc "A unit that left the field entirely."
  @spec onleft(Group.t(), mover()) :: :ok
  def onleft(%Group{} = group, {unit_type, unit_id} = mover) do
    case spec(group) do
      {:ok, spec} ->
        onleft(kind(group), group, spec, mover, unit_type, unit_id)

      :error ->
        if ensemble?(group) and group.skill_id != @hermode, do: end_own_dancing(group, mover)
    end

    :ok
  end

  defp onleft(:quagmire, _group, _spec, _mover, :mob, _unit_id), do: :ok

  defp onleft(:solo, _group, spec, _mover, :player, unit_id),
    do: linger(unit_id, spec.status_type, Map.fetch!(spec, :linger_ms))

  defp onleft(:ensemble, group, spec, mover, unit_type, unit_id) do
    if group.skill_id != @hermode, do: end_own_dancing(group, mover)

    if group.skill_id != @lullaby,
      do: Interpreter.remove_status(unit_type, unit_id, spec.status_type)
  end

  defp onleft(_kind, _group, spec, _mover, unit_type, unit_id),
    do: Interpreter.remove_status(unit_type, unit_id, spec.status_type)

  # Restarts a held, not yet lingering entry at the linger, which the client's
  # icon does not show; a lost replace reads again, so an entry ended meanwhile
  # is left ended.
  defp linger(unit_id, status_type, linger_ms) do
    case StatusStorage.get_status(:player, unit_id, status_type) do
      %StatusEntry{val4: val4} = held when val4 in [nil, 0] ->
        lingering = %{held | val4: 1, expires_at: System.monotonic_time(:millisecond) + linger_ms}

        if StatusStorage.replace_status_if_current(
             :player,
             unit_id,
             status_type,
             held,
             lingering
           ),
           do: StatusTickManager.arm(:player, unit_id, lingering),
           else: linger(unit_id, status_type, linger_ms)

      _lingering_or_absent ->
        :ok
    end
  end

  @doc """
  Meets a solo song or dance status whose time ran out: `:renewed` for the
  song's whole lifetime, its linger forgotten, while the unit still stands as a
  target on a sound cell of that song, `:end` otherwise. An unlinked
  performer's own song is never renewed, nor is any song in renewal mode, where
  songs have no field. Only the stored deadline moves: the status neither starts
  again nor shows the client anything.
  """
  @spec renew_song(mover(), StatusEntry.t()) :: :renewed | :end
  def renew_song({unit_type, unit_id} = mover, %StatusEntry{type: status_type} = held) do
    with :pre_renewal <- GameMode.mode(),
         {group, _cell} <- song_under(mover, status_type),
         expires_at = System.monotonic_time(:millisecond) + lifetime(group),
         renewed = %{held | val4: 0, expires_at: expires_at},
         true <-
           StatusStorage.replace_status_if_current(unit_type, unit_id, status_type, held, renewed) do
      unless stays_on_song?(mover, status_type), do: dissonance_step(group, mover)
      :renewed
    else
      _ends -> :end
    end
  end

  defp stays_on_song?(mover, status_type) do
    case song_under(mover, status_type) do
      {%Group{vacating: vacating}, cell} -> cell not in vacating
      nil -> false
    end
  end

  defp song_under({unit_type, unit_id} = mover, status_type) do
    with {:ok, {x, y, map_name}} <- SpatialIndex.get_unit_position(unit_type, unit_id),
         cell = {x, y},
         groups = Storage.get_groups_at_cell(map_name, x, y),
         %Group{} = group <- Enum.find(groups, &song_on?(&1, cell, status_type)),
         false <- Overlap.dissonant?(group, cell),
         true <- living?(mover) and target?(group, mover),
         :left <- onout(group, mover) do
      {group, cell}
    else
      _none -> nil
    end
  end

  defp song_on?(group, cell, status_type) do
    kind(group) == :solo and cell in group.cells and
      match?({:ok, %{status_type: ^status_type}}, spec(group))
  end

  @doc """
  A unit removed from play while on the field: a target runs `on_out` (the
  handler's callback, run by the caller) and then `onleft`; a non-target that
  performs this ensemble runs `onleft` alone.
  """
  @spec leave(Group.t(), mover(), (mover() -> :ok)) :: :ok
  def leave(%Group{} = group, mover, on_out) do
    cond do
      target?(group, mover) ->
        on_out.(mover)
        onleft(group, mover)

      ensemble_performer?(group, mover) ->
        onleft(group, mover)

      true ->
        :ok
    end
  end

  @doc """
  Cells vanishing under their occupants: a target runs `on_out` and, unless it
  is an unlinked solo performer on its own song, `onleft`; a non-target runs
  `onleft` when the field is a solo song or dance, or its own ensemble.
  """
  @spec out(Group.t(), [Group.cell()], (mover() -> :ok)) :: :ok
  def out(%Group{} = group, cells, on_out) do
    if kind(group) == :solo, do: mark_vacating(group.group_id, cells)

    group
    |> occupants(cells)
    |> Enum.each(&vanish(group, &1, on_out))
  end

  # The caller's write that drops the cells drops the mark with them.
  defp mark_vacating(group_id, cells) do
    if group = Storage.get(group_id), do: Storage.update(%{group | vacating: cells})
  end

  defp vanish(group, mover, on_out) do
    cond do
      target?(group, mover) ->
        on_out.(mover)
        if onout(group, mover) == :left, do: onleft(group, mover)

      kind(group) == :solo or (kind(group) == :ensemble and caster?(group, mover)) ->
        onleft(group, mover)

      true ->
        :ok
    end
  end

  @doc "Places every target standing on `cells` (a placement or a song's new cells)."
  @spec place(Group.t(), [Group.cell()], [non_neg_integer()]) :: :ok
  def place(%Group{} = group, cells, except \\ []) do
    group
    |> occupants(cells)
    |> Enum.each(fn mover -> if target?(group, mover), do: onplace(group, mover, except) end)
  end

  @doc """
  A song or dance stopped covering `cells`: an occupant of a song cell that is
  no longer dissonant is placed on it again.
  """
  @spec overlap_removed(Group.t(), [Group.cell()]) :: :ok
  def overlap_removed(%Group{state: %{performance: %{kind: kind}}} = group, cells)
      when kind in [:song, :dance] do
    Enum.each(cells, fn {x, y} = cell ->
      group.map_name
      |> Storage.get_groups_at_cell(x, y)
      |> Enum.filter(&match?(%{performance: %{kind: ^kind}}, &1.state))
      |> Enum.reject(
        &(&1.group_id == group.group_id or Overlap.dissonant?(&1, cell, [group.group_id]))
      )
      |> Enum.each(&place(&1, [cell], [group.group_id]))
    end)
  end

  def overlap_removed(%Group{}, _cells), do: :ok

  @doc "The combat units standing on any of `cells`."
  @spec occupants(Group.t(), [Group.cell()]) :: [mover()]
  def occupants(%Group{map_name: map_name}, cells) do
    cells
    |> Enum.flat_map(fn {x, y} -> SpatialIndex.get_all_units_in_range(map_name, x, y, 0) end)
    |> Enum.uniq()
    |> Enum.filter(&(elem(&1, 0) in [:player, :mob, :homunculus]))
  end

  defp start(group, spec, {unit_type, unit_id} = mover) do
    params =
      spec
      |> params_for(mover)
      |> normalize()
      |> Keyword.put(:duration, lifetime(group) + extra_ms(group))

    case Interpreter.apply_status(unit_type, unit_id, spec.status_type, params) do
      :ok ->
        :ok

      {:error, _reason} = error ->
        Logger.error(
          "Field status #{spec.status_type} failed for #{unit_type}:#{unit_id} " <>
            "skill=#{group.skill_name}: #{inspect(error)}"
        )
    end
  end

  defp lifetime(group), do: group.expires_at - group.created_at

  defp extra_ms(group), do: if(kind(group) == :solo, do: Manager.tick_interval(), else: 0)

  defp end_own_dancing(%Group{skill_id: skill_id}, {unit_type, unit_id}) do
    case StatusStorage.get_status(unit_type, unit_id, :sc_dancing) do
      %StatusEntry{val1: ^skill_id} ->
        Interpreter.remove_status(unit_type, unit_id, :sc_dancing, owner_refresh: :notify)

      _other ->
        :ok
    end
  end

  defp dissonant_cell?(group, {unit_type, unit_id}, except) do
    case SpatialIndex.get_unit_position(unit_type, unit_id) do
      {:ok, {x, y, map_name}} when map_name == group.map_name ->
        Overlap.dissonant?(group, {x, y}, except)

      _ ->
        false
    end
  end

  defp songs_at(%Group{state: %{performance: %{kind: kind}}} = group, {unit_type, unit_id}) do
    case SpatialIndex.get_unit_position(unit_type, unit_id) do
      {:ok, {x, y, map_name}} when map_name == group.map_name ->
        map_name
        |> Storage.get_groups_at_cell(x, y)
        |> Enum.filter(&match?(%{performance: %{kind: ^kind}}, &1.state))

      _ ->
        [group]
    end
  end

  defp kind(%Group{skill_name: :wz_quagmire}), do: :quagmire
  defp kind(%Group{state: %{performance: %{kind: :ensemble}}}), do: :ensemble
  defp kind(%Group{state: %{performance: %{kind: kind}}}) when kind in [:song, :dance], do: :solo
  defp kind(%Group{}), do: :field

  defp ensemble?(group), do: kind(group) == :ensemble

  defp caster?(%Group{caster_type: type, caster_id: id}, mover), do: mover == {type, id}

  defp excluded_performer?(group, mover),
    do: caster?(group, mover) and not SoulLink.held?(mover, :bard_dancer)

  defp performer?(%Group{state: %{performance: %{performers: performers}}} = group, mover) do
    case mover do
      {:player, id} -> id in performers or caster?(group, mover)
      _ -> caster?(group, mover)
    end
  end

  defp performer?(group, mover), do: caster?(group, mover)

  defp grants?(%{grants?: grants?}, mover), do: grants?.(mover)
  defp grants?(_spec, _mover), do: true

  defp on_place(%{on_place: on_place}, mover), do: on_place.(mover)
  defp on_place(_spec, _mover), do: :ok

  defp params_for(%{params: params}, {unit_type, unit_id}) when is_function(params, 2),
    do: params.(unit_type, unit_id)

  defp params_for(%{params: params}, _mover), do: params

  defp normalize(params) when is_list(params), do: params
  defp normalize(params) when is_map(params), do: Map.to_list(params)

  defp living?({unit_type, unit_id}) do
    case UnitRegistry.get_unit(unit_type, unit_id) do
      {:ok, {_module, state, _pid}} -> Unit.living?(state)
      _ -> false
    end
  end

  defp handler_for(%Group{handler: handler}) when not is_nil(handler), do: {:ok, handler}
  defp handler_for(%Group{skill_name: skill_name}), do: Catalog.ground_module_for(skill_name)
end
