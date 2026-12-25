defmodule Aesir.ZoneServer.Mmo.Combat.Survival do
  @moduledoc """
  Whether a target is alive after a hit, as the attacking side sees it without
  waiting for the target's own session.

  Damage below its HP leaves any target alive. A player also outlives a killing
  hit it comes back from: one its guardian angel saves it from, or one Kaizel
  answers (`RevivalHandler`). Its session may settle that hit before, while or
  after the attacker asks. Both ways back publish the player's invincibility no
  later than they use themselves up, and hits do not land on an invincible
  player, so one found invincible after a killing hit came back from it.

  A hit below the target's HP is answered without reading anything.
  """

  alias Aesir.ZoneServer.Mmo.Combat.DelayedHit
  alias Aesir.ZoneServer.Unit
  alias Aesir.ZoneServer.Unit.Player.Handlers.RevivalHandler
  alias Aesir.ZoneServer.Unit.Player.Invincibility
  alias Aesir.ZoneServer.Unit.Player.PlayerState
  alias Aesir.ZoneServer.Unit.UnitRegistry

  @typedoc "A hit's target known by identity: a combatant, or its type and id."
  @type target :: %{
          required(:unit_type) => Unit.unit_type(),
          required(:unit_id) => integer(),
          optional(atom()) => term()
        }

  @doc """
  Whether the unit outlives `damage`, given its state before the hit. A state
  without HP never does. A player already invincible before the hit gains
  nothing from being so after it.
  """
  @spec outlives?(struct(), integer()) :: boolean()
  def outlives?(%PlayerState{character_id: id} = player, damage) do
    hp_left?(player, damage) or revives?(id) or
      (not Invincibility.active?(player) and Invincibility.active?({:player, id}))
  end

  def outlives?(target_state, damage), do: hp_left?(target_state, damage)

  @doc "`outlives?/2` for a target known by identity and its HP before the hit (nil when unknown)."
  @spec outlives?(target(), integer() | nil, integer()) :: boolean()
  def outlives?(_target, hp, damage) when is_integer(hp) and hp > damage, do: true

  def outlives?(%{unit_type: :player, unit_id: id}, hp, _damage) when is_integer(hp),
    do: revives?(id) or Invincibility.active?({:player, id})

  def outlives?(_target, _hp, _damage), do: false

  @doc """
  Whether a hit's effects can reach the unit: it is alive, or it is a player at
  0 HP whose session is still settling a death it comes back from.
  """
  @spec reachable?(struct()) :: boolean()
  def reachable?(%PlayerState{action_state: action} = player) when action != :dead,
    do: Unit.living?(player) or outlives?(player, 0)

  def reachable?(unit_state), do: Unit.living?(unit_state)

  defp hp_left?(target_state, damage) do
    hp = DelayedHit.hp(target_state)
    is_integer(hp) and hp > damage
  end

  defp revives?(id) do
    case UnitRegistry.get_unit(:player, id) do
      {:ok, {_module, %PlayerState{} = player, _pid}} ->
        RevivalHandler.saved_by_angel?(player) or RevivalHandler.held_kaizel(player) != nil

      _gone ->
        false
    end
  end
end
