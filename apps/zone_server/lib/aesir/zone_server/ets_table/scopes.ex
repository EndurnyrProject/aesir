defmodule Aesir.ZoneServer.EtsTable.Scopes do
  @moduledoc """
  Declares who owns the rows of every runtime table.

  Stopping a map clears its `:map_owned` tables and the `:npc_owned` rows of its
  NPCs through the functions named here, so a table that is not listed, or is
  listed with the wrong scope, leaks rows when a map stops.

  This is a module of its own, not part of `Aesir.ZoneServer.EtsTable`, because
  most of the zone imports that module at compile time and would be recompiled
  whenever one of the stores named here changed.
  """

  alias Aesir.ZoneServer.Map.Cell
  alias Aesir.ZoneServer.Map.MapFlags
  alias Aesir.ZoneServer.Mmo.ItemDrop.GroundItemStore
  alias Aesir.ZoneServer.Mmo.Skill.Unit.Manager, as: SkillUnitManager
  alias Aesir.ZoneServer.Mmo.WaitingRoom
  alias Aesir.ZoneServer.Mmo.Woe.CastleStore
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Session
  alias Aesir.ZoneServer.Npc.Touch
  alias Aesir.ZoneServer.Unit.Movement

  @typedoc """
  Who owns a table's rows.

  - `{:map_owned, {module, function}}`: rows belong to a map; `module.function(map_name)`
    removes that map's rows and nothing else.
  - `{:npc_owned, {module, function}}`: rows belong to an NPC; `module.function(gid)`
    removes that NPC's rows and nothing else.
  - `:unit_owned`: rows belong to a unit and are removed when the unit leaves.
  - `:static`: data loaded at boot.
  - `:node`: runtime state of the node as a whole.
  """
  @type t ::
          {:map_owned, {module(), atom()}}
          | {:npc_owned, {module(), atom()}}
          | :unit_owned
          | :static
          | :node

  @doc "The scope of every table `Aesir.ZoneServer.EtsTable` creates, by its logical name."
  @spec shared() :: [{atom(), t()}]
  def shared do
    cells = {:map_owned, {Cell, :clear_map}}
    skill_units = {:map_owned, {SkillUnitManager, :clear_map}}
    castles = {:map_owned, {CastleStore, :clear_map}}

    [
      player_positions: :unit_owned,
      spatial_index: :unit_owned,
      visibility_pairs: :unit_owned,
      map_units: :unit_owned,
      movement_dirty: {:map_owned, {Movement, :clear_map}},
      map_cache: :static,
      dynamic_cell_contributions: cells,
      dynamic_cell_source_index: cells,
      dynamic_cell_coordinate_index: cells,
      player_statuses: :unit_owned,
      status_counters: :unit_owned,
      status_effect_definitions: :static,
      unit_registry: :unit_owned,
      unit_registry_id_index: :unit_owned,
      skill_units: skill_units,
      skill_unit_cells: skill_units,
      skill_unit_id_cursor: :node,
      skill_unit_coordinate_index: skill_units,
      skill_unit_caster_index: skill_units,
      skill_unit_target_index: skill_units,
      skill_unit_group_cells_index: skill_units,
      skill_unit_group_observers: skill_units,
      skill_unit_due_index: skill_units,
      skill_unit_expiry_index: skill_units,
      skill_unit_observer_groups: skill_units,
      skill_unit_map_index: skill_units,
      vending_registry: :unit_owned,
      ground_items: {:map_owned, {GroundItemStore, :clear_map}},
      server_temp_vars: :node,
      npc_vars: :node,
      npc_poses: {:map_owned, {Relocation, :clear_map}},
      # A player room's allocated id never equals an NPC gid.
      waiting_rooms: {:npc_owned, {WaitingRoom, :delete}},
      map_flag_overrides: {:map_owned, {MapFlags, :clear_map}},
      castle_states: castles,
      castle_treasure: castles,
      castle_guardians: castles
    ]
  end

  @doc "The scope of every table `Aesir.ZoneServer.Npc.SessionSupervisor` creates."
  @spec npc() :: [{atom(), t()}]
  def npc do
    session = {:npc_owned, {Session, :clear_npc}}

    [
      npc_session_flags: session,
      npc_display_overrides: session,
      npc_touching: {:npc_owned, {Touch, :clear_npc}}
    ]
  end
end
