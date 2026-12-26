defmodule Aesir.ZoneServer.Content.Npc.PreRe.Jobs.Novice.Novice.TrainingRooms do
  @moduledoc """
  The training castle's rooms share one map but are separated by walls.
  Only show markers in the room the novice can reach without a warp.
  """

  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl

  @doc "Whether the player is a novice in the indicated training room."
  @spec novice_in?(Ctx.t(), :reception | :classroom | :combat) :: boolean()
  def novice_in?(ctx, room) do
    current_room(Dsl.position(ctx)) == room and Dsl.class(ctx) == :novice
  end

  defp current_room({_x, y, _map}) when y < 50, do: :reception
  defp current_room({_x, y, _map}) when y < 140, do: :classroom
  defp current_room({x, _y, _map}) when x < 100, do: :combat
  defp current_room(_position), do: :optional_lessons
end
