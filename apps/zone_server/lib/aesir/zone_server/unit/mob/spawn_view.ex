defmodule Aesir.ZoneServer.Unit.Mob.SpawnView do
  @moduledoc """
  Builds the outbound mob `UnitSpawn` wire message from server-side mob state
  and broadcasts spawn/HP/despawn visibility packets to nearby players.

  Mirrors `Player.SpawnView` for the mob spawn domain.
  """

  alias Aesir.Net.Resurrect
  alias Aesir.Net.SpriteChange
  alias Aesir.Net.UnitDespawn
  alias Aesir.Net.UnitHp
  alias Aesir.Net.UnitSpawn
  alias Aesir.ZoneServer.Config
  alias Aesir.ZoneServer.Constants.DespawnReason
  alias Aesir.ZoneServer.Constants.ObjectType
  alias Aesir.ZoneServer.Mmo.StatusEffect.StatusDisplay
  alias Aesir.ZoneServer.Unit.Broadcast
  alias Aesir.ZoneServer.Unit.Mob.MobState

  @doc """
  Builds the `UnitSpawn` describing `mob_state`'s mob for a nearby observer.
  """
  @spec build(MobState.t()) :: UnitSpawn.t()
  def build(%MobState{} = mob_state) do
    %{
      body_state: body_state,
      health_state: health_state,
      effect_state: effect_state,
      virtue: virtue
    } =
      StatusDisplay.spawn_state(:mob, mob_state.instance_id)

    %UnitSpawn{
      object_type: ObjectType.mob(),
      aid: mob_state.instance_id,
      gid: mob_state.instance_id,
      speed: mob_state.calculated.speed,
      body_state: body_state,
      health_state: health_state,
      effect_state: effect_state,
      virtue: virtue,
      job: mob_state.mob_id,
      sex: 0,
      x: mob_state.x,
      y: mob_state.y,
      dir: mob_state.dir,
      clevel: MobState.get_level(mob_state),
      max_hp: mob_state.calculated.max_hp,
      hp: mob_state.hp,
      is_boss: MobState.is_boss?(mob_state),
      aggressive: MobState.aggressive?(mob_state),
      name: MobState.display_name(mob_state),
      moving: false
    }
  end

  @doc """
  Broadcasts a mob spawn packet to nearby players and returns it. The icons of
  the statuses the mob still holds, after a warp, follow it.
  """
  @spec notify_spawn(MobState.t()) :: {:ok, UnitSpawn.t()}
  def notify_spawn(%MobState{} = mob_state) do
    packet = build(mob_state)
    broadcast_to_nearby_players(mob_state, packet)

    :mob
    |> StatusDisplay.active_icons(mob_state.instance_id)
    |> Enum.each(&broadcast_to_nearby_players(mob_state, &1))

    {:ok, packet}
  end

  @doc "Shows a monster returning to life in place and updates its health bar."
  @spec notify_rebirth(MobState.t()) :: {:ok, UnitHp.t()}
  def notify_rebirth(%MobState{} = state) do
    broadcast_to_nearby_players(state, %Resurrect{gid: state.instance_id, type: 0})
    notify_hp_update(state)
  end

  @doc """
  Broadcasts an HP update packet for `mob_state` to nearby players and returns it.
  """
  @spec notify_hp_update(MobState.t()) :: {:ok, UnitHp.t()}
  def notify_hp_update(%MobState{} = mob_state) do
    packet = %UnitHp{
      id: mob_state.instance_id,
      hp: max(0, mob_state.hp),
      max_hp: max(1, mob_state.calculated.max_hp)
    }

    broadcast_to_nearby_players(mob_state, packet)
    {:ok, packet}
  end

  @doc """
  Broadcasts a class-change packet to nearby players: the monster's new form
  takes the shape its form id names, without a respawn.
  """
  @spec notify_class_change(MobState.t()) :: {:ok, SpriteChange.t()}
  def notify_class_change(%MobState{} = mob_state) do
    packet = %SpriteChange{gid: mob_state.instance_id, type: 0, val: mob_state.mob_id, val2: 0}
    broadcast_to_nearby_players(mob_state, packet)
    {:ok, packet}
  end

  @doc """
  Broadcasts a despawn packet for `mob_state` with `reason` (a death by
  default) to nearby players and returns it.
  """
  @spec notify_despawn(MobState.t(), non_neg_integer()) :: {:ok, UnitDespawn.t()}
  def notify_despawn(%MobState{} = mob_state, reason \\ DespawnReason.died()) do
    packet = %UnitDespawn{gid: mob_state.instance_id, reason: reason}

    broadcast_to_nearby_players(mob_state, packet)
    {:ok, packet}
  end

  @doc """
  Broadcasts the despawn of a warped mob `instance_id` to the players in view
  of the cell it left, with the `DespawnReason` `reason` (teleport by default).
  """
  @spec notify_teleported(pos_integer(), {integer(), integer(), String.t()}, non_neg_integer()) ::
          :ok
  def notify_teleported(instance_id, {x, y, map_name}, reason \\ DespawnReason.teleport()) do
    packet = %UnitDespawn{gid: instance_id, reason: reason}

    Broadcast.to_in_range(map_name, x, y, Config.view_range(), packet)
  end

  defp broadcast_to_nearby_players(%MobState{} = mob_state, packet) do
    Broadcast.to_in_range(
      mob_state.map_name,
      mob_state.x,
      mob_state.y,
      Config.view_range(),
      packet
    )
  end
end
