defmodule Aesir.ZoneServer.Mmo.Skills.StarGladiator.Info do
  @moduledoc "Private Feeling and Hatred feedback for the owning connection."

  alias Aesir.Net.StarGladiatorInfo
  alias Aesir.ZoneServer.Mmo.Skill.StarGladiator
  alias Aesir.ZoneServer.Network.MessageRouter

  alias Aesir.ZoneServer.Unit.Player.SessionState

  @doc "Sends a result once, after the owning session commits the cast or reply."
  @spec drain(SessionState.t()) :: SessionState.t()
  def drain(%{game_state: %{pending_star_gladiator_info: {result, slot, value}} = player} = state) do
    send_result(state.connection_pid, result, slot, value)
    %{state | game_state: %{player | pending_star_gladiator_info: nil}}
  end

  def drain(state), do: state

  @results %{saved: :SAVED, existing: :EXISTING}
  @slots %{sun: :SUN, moon: :MOON, star: :STAR}

  @doc "Reports a new or previously saved map or class."
  @spec send_result(
          pid() | nil,
          :saved | :existing,
          StarGladiator.slot(),
          String.t() | non_neg_integer()
        ) :: :ok
  def send_result(nil, _, _, _), do: :ok

  def send_result(connection_pid, result, slot, value) do
    MessageRouter.send_to(connection_pid, %StarGladiatorInfo{
      result: Map.fetch!(@results, result),
      slot: Map.fetch!(@slots, slot),
      designation: designation(value)
    })
  end

  @doc "Reports the loss of all designations together."
  @spec reset(pid() | nil) :: :ok
  def reset(nil), do: :ok

  def reset(connection_pid) do
    MessageRouter.send_to(connection_pid, %StarGladiatorInfo{result: :RESET, slot: :NONE})
  end

  defp designation(name) when is_binary(name), do: {:map_name, name}
  defp designation(id) when is_integer(id) and id >= 0, do: {:class_id, id}
end
