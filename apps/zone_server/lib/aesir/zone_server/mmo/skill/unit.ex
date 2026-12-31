defmodule Aesir.ZoneServer.Mmo.Skill.Unit do
  @moduledoc """
  Facade for placing ground skill-units (design §"Behavior dispatch").

  A ground skill's auto-derived `cast/4` calls `place/4` instead of dealing
  damage directly: it resolves the skill's `Skill.Ground` module via
  `Skill.Catalog`, runs `on_place` to compute the footprint and timing, inserts
  the resulting `Group` through `Skill.Unit.Manager`, and broadcasts the
  ground-cast animation to nearby players after the state is committed.
  """

  alias Aesir.Commons.Utils.ServerTick
  alias Aesir.Net.GroundSkill
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.LineOfSight
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Ground
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Group
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Registration
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Storage
  alias Aesir.ZoneServer.Mmo.Skill.Unit.View
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState
  alias Aesir.ZoneServer.Unit.Player.PlayerState

  @paid_refusals [:no_walkable_cells, :land_protector]

  @doc """
  Whether a placement refusal is one the reference pays for and ends silently.

  During placement the reference drops every blocked cell and deletes a group
  that keeps none, then still runs its cast-end tail: a footprint with no
  surviving cell, or one Land Protector swept away, is not a cast failure. A
  reiteration-cap refusal and an internal registry error keep their unpaid
  contract.
  """
  @spec paid_refusal?(term()) :: boolean()
  def paid_refusal?(reason), do: reason in @paid_refusals

  @doc """
  Places a ground skill-unit cast by `caster_state` at cell `{x, y}`.

  Resolves the skill's behaviour module, runs `on_place/1`, inserts the group with
  `next_tick_at = now + interval` and `expires_at = now + duration`, and broadcasts
  one `GroundSkill` (the cast animation) to players in range.

  Returns `{:error, :no_skill_unit_behaviour}` when the skill has no registered
  ground-unit behaviour, or `{:error, :unknown_skill}` when the skill name is not
  in the catalog.
  """
  @spec place(PlayerState.t() | MobState.t(), atom(), non_neg_integer(), {integer(), integer()}) ::
          {:ok, Group.t()} | {:error, term()}
  def place(caster_state, skill_name, level, cell),
    do: place(caster_state, skill_name, level, cell, origin: :direct)

  @doc """
  Places a ground skill with atomic caller-provided state and cast origin.

  `:state` is merged with the skill's `on_place/1` state before registration.
  `:origin` defaults to `:direct` and records which validated entry point caused
  the placement without changing placement validation. `:cast_ended_at` can
  supply the monotonic sample when cast-end logic already read it.
  """
  @spec place(
          PlayerState.t() | MobState.t(),
          atom(),
          non_neg_integer(),
          {integer(), integer()},
          keyword()
        ) :: {:ok, Group.t()} | {:error, term()}
  def place(caster_state, skill_name, level, {x, y}, opts) do
    initial_state =
      opts
      |> Keyword.get(:state, %{})
      |> Map.put(:cast_origin, Keyword.get(opts, :origin, :direct))

    with {:ok, _module} <- module_for(skill_name),
         {:ok, definition} <- skill_definition(skill_name) do
      caster_state
      |> build_group(definition.id, skill_name, level, {x, y}, initial_state)
      |> place_group({caster_state.x, caster_state.y}, opts[:cast_ended_at])
    end
  end

  @doc """
  Runs a prepared group's `on_place/1` and registers the resulting placement.

  The seam `place/4` shares with casters that have no `PlayerState` — ground
  mob skills (e.g. `NpcGroundattack`, `NpcEarthquake`) build their own `Group`
  (`caster_type: :mob`) and get the identical footprint, path check,
  registration and cast broadcast.
  `origin` is the caster's cell: it is stamped onto the group before `on_place/1`
  runs (so directional skills read it without calling back into the caster's
  process) and drives the placement's optional path check.
  The cast-end time is read before `on_place/1` and stored as `cast_ended_at`;
  family placement samples the donor's remaining duration after layout.
  `created_at`, the base of the group's timers, is read after any family clear
  and before the cell checks.

  The field is registered on the node running its map. That is another node for a
  player whose warp there waits for its client: the group then gets its id and
  every time from that node. A registration it does not confirm is an error and
  is not repeated.
  """
  @spec place_group(Group.t(), {integer(), integer()}) :: {:ok, Group.t()} | {:error, term()}
  def place_group(%Group{} = group, origin), do: place_group(group, origin, nil)

  defp place_group(%Group{} = group, origin, cast_ended_at) do
    all_targets =
      group.caster_type == :player and
        group.skill_name in [
          :wz_quagmire,
          :am_demonstration,
          :ht_skidtrap,
          :ht_landmine,
          :ht_anklesnare,
          :ht_shockwave,
          :ht_sandman,
          :ht_flasher,
          :ht_freezingtrap,
          :ht_blastmine,
          :ht_claymoretrap
        ] and MapFlags.versus?(group.map_name)

    group = %{
      group
      | origin: origin,
        field_all_targets: all_targets,
        cast_ended_at: cast_ended_at || Manager.default_clock()
    }

    with {:ok, module} <- module_for(group.skill_name),
         {:ok, placement} = module.on_place(group),
         policy = Map.get(placement, :lifecycle_policy, group.lifecycle_policy),
         {:ok, placed} <- register_on_owner(%{group | lifecycle_policy: policy}, placement) do
      maybe_announce(placed, Map.get(placement, :announce, true))
      {:ok, placed}
    end
  end

  @doc """
  Fetches a stored ground skill-unit group by `group_id`.

  Returns `:error` when the group is no longer alive (expired or destroyed).
  """
  @spec fetch(non_neg_integer()) :: {:ok, Group.t()} | :error
  def fetch(group_id) do
    case Storage.get(group_id) do
      nil -> :error
      %Group{} = group -> {:ok, group}
    end
  end

  @doc """
  Merges `state` into a stored group's per-skill `state` map.

  A no-op when the group is already gone, so a caller racing a teardown never
  resurrects it.
  """
  @spec update_state(non_neg_integer(), map()) :: :ok
  def update_state(group_id, state), do: Manager.update_state(group_id, state)

  @doc "Atomically spends one qualifying hit from a Safety Wall's shared budget."
  @spec absorb_safetywall_hit(non_neg_integer(), pos_integer()) ::
          Manager.safetywall_absorb_result()
  def absorb_safetywall_hit(group_id, damage),
    do: Manager.absorb_safetywall_hit(group_id, damage)

  @doc """
  Destroys a ground skill-unit group by `group_id` (rAthena `skill_delunitgroup`).

  Runs the skill's `on_expire/1` cleanup hook and deletes the group from storage.
  A no-op when the group is already gone. Used when a unit dies ahead of its
  duration, e.g. a Safety Wall whose hit/shield budget is exhausted.
  """
  @spec destroy(non_neg_integer()) :: :ok
  def destroy(group_id), do: Manager.destroy(group_id)

  @doc "Requests group teardown asynchronously from a status or manager callback."
  @spec destroy_async(non_neg_integer()) :: :ok
  def destroy_async(group_id), do: Manager.destroy_async(group_id)

  @doc "Destroys named ground skill-unit groups whose footprints intersect a square range."
  @spec destroy_in_range(String.t(), {integer(), integer()}, non_neg_integer(), [atom()]) :: :ok
  def destroy_in_range(map_name, {x, y}, radius, names) do
    map_name
    |> in_range(x, y, radius)
    |> Enum.filter(&(&1.skill_name in names))
    |> Enum.each(&destroy(&1.group_id))

    :ok
  end

  @doc "Builds the complete visible skill-unit snapshot for a map."
  @spec snapshot(String.t()) :: Aesir.Net.SkillUnitSnapshot.t()
  def snapshot(map_name) do
    groups =
      Storage.all()
      |> Enum.filter(&(&1.map_name == map_name and Group.public?(&1)))
      |> Enum.map(&{&1, Storage.get_cells_by_group(&1.group_id)})

    View.snapshot(groups, ServerTick.now())
  end

  @doc "Returns materialized groups whose footprints intersect a square range."
  @spec in_range(String.t(), integer(), integer(), non_neg_integer()) :: [Group.t()]
  def in_range(map_name, x, y, range),
    do: Storage.get_visible_groups_in_range(map_name, x, y, range)

  @doc "Returns groups visible to an observer whose footprints intersect a square range."
  @spec in_range(String.t(), integer(), integer(), non_neg_integer(), integer(), integer() | nil) ::
          [
            Group.t()
          ]
  def in_range(map_name, x, y, range, observer_id, observer_party_id) do
    map_name
    |> Storage.get_visible_groups_in_range(x, y, range)
    |> Enum.filter(&Group.visible_to?(&1, observer_id, observer_party_id))
  end

  defp module_for(skill_name) do
    case Catalog.ground_module_for(skill_name) do
      {:ok, module} -> {:ok, module}
      :error -> {:error, :no_skill_unit_behaviour}
    end
  end

  defp skill_definition(skill_name) do
    case Catalog.by_name(skill_name) do
      {:ok, definition} -> {:ok, definition}
      :error -> {:error, :unknown_skill}
    end
  end

  defp build_group(caster_state, skill_id, skill_name, level, {x, y}, initial_state) do
    {caster_id, caster_type, party_id} = caster_identity(caster_state)

    %Group{
      group_id: new_group_id(),
      skill_id: skill_id,
      skill_name: skill_name,
      level: level,
      caster_id: caster_id,
      caster_type: caster_type,
      party_id: party_id,
      map_name: caster_state.map_name,
      center: {x, y},
      state: initial_state
    }
  end

  defp new_group_id, do: System.unique_integer([:monotonic, :positive])

  defp caster_identity(%PlayerState{character_id: character_id, party_id: party_id}),
    do: {character_id, :player, party_id}

  defp caster_identity(%MobState{instance_id: instance_id}), do: {instance_id, :mob, nil}

  # A cell off the map is skipped; so is a cell a unit cannot stand on, except
  # for a song or dance, and a PathCheck cell with no straight line to the
  # caster. A footprint left empty still reaches the manager, which clears the
  # caster's family before refusing it.
  defp accepted_cells(%Group{map_name: map_name} = group, cells, origin, path_check?) do
    case MapCache.get(map_name) do
      {:ok, %{xs: width, ys: height}} ->
        Enum.filter(cells, fn {x, y} = cell ->
          x > 0 and x < width and y > 0 and y < height and
            standable?(group, cell) and
            (not path_check? or LineOfSight.clear?(map_name, cell, origin))
        end)

      {:error, :not_found} ->
        []
    end
  end

  defp standable?(%Group{state: %{performance: _}}, _cell), do: true
  defp standable?(%Group{map_name: map_name}, {x, y}), do: Cell.traversable?(map_name, x, y)

  defp register_on_owner(%Group{map_name: map} = group, placement) do
    if Owner.serves?(map) do
      register_placement(group, placement)
    else
      args = [%{group | redirect_pid: self()}, placement]

      with {:ok, registered} <-
             Owner.call(map, __MODULE__, :register_foreign, args, kind: :write, timeout: 1_000),
           do: registered
    end
  end

  @doc "Registers on this node a field prepared on another one, with this node's id and clock."
  @spec register_foreign(Group.t(), Ground.placement()) :: {:ok, Group.t()} | {:error, term()}
  def register_foreign(%Group{} = group, placement) do
    register_placement(
      %{group | group_id: new_group_id(), cast_ended_at: Manager.default_clock()},
      placement
    )
  end

  defp register_placement(
         %Group{lifecycle_policy: %{exclusive_family: nil, family_companion: nil}} = group,
         placement
       ) do
    group = prepare_placement(group, placement, Manager.default_clock(), placement.duration)
    with :ok <- Manager.register(group), do: {:ok, group}
  end

  # The donor is read before the time is sampled: a tick that reaps it after the
  # read can only reap one with no time left at that sample.
  defp register_placement(group, placement) do
    donor = Registration.family_donor(group)
    Manager.place_family(group, placement, {Manager.default_clock(), donor})
  end

  @doc "Stamps a placement's timers and filters its candidate cells."
  @spec prepare_placement(Group.t(), Ground.placement(), integer(), non_neg_integer()) ::
          Group.t()
  def prepare_placement(%Group{} = group, placement, now, duration) do
    cells =
      accepted_cells(group, placement.cells, group.origin, Map.get(placement, :path_check, false))

    initial_delay = Map.get(placement, :initial_delay, placement.interval)
    state = Map.merge(group.state, placement_state(placement))

    %{
      group
      | cells: cells,
        created_at: now,
        visibility: Map.get(placement, :visibility, :public),
        state: state,
        interval: placement.interval,
        unit_range: Map.get(placement, :unit_range),
        no_overlap: Map.get(placement, :no_overlap, false),
        single_pass: Map.get(placement, :single_pass, false),
        path_check: Map.get(placement, :path_check, false),
        next_tick_at: now + initial_delay,
        expires_at: now + duration
    }
  end

  defp placement_state(%{cell_attrs: cell_attrs, state: state}),
    do: Map.put(state, :cell_attrs, cell_attrs)

  defp placement_state(%{state: state}), do: state

  defp maybe_announce(group, true), do: broadcast_groundskill(group)
  defp maybe_announce(_group, false), do: :ok

  defp broadcast_groundskill(%Group{center: {x, y}} = group) do
    packet = %GroundSkill{
      skill_id: group.skill_id,
      src_id: group.caster_id,
      level: group.level,
      x: x,
      y: y,
      server_tick: ServerTick.now()
    }

    Broadcast.to_in_range(group.map_name, x, y, Config.view_range(), packet)
  end
end
