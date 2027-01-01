defmodule Aesir.ZoneServer.Npc.Relocation.LocalWriter do
  @moduledoc "Serializes writes for floating NPCs and unplaced maps without coordinators."
  use GenServer
  alias Aesir.ZoneServer.Npc.Relocation

  @doc false
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)
  @impl true
  def init(nil), do: {:ok, nil}
  @impl true
  def handle_call({:move_npc, target, x, y, heading}, _, state) do
    {:reply, Relocation.commit(target, x, y, heading), state}
  end
end
