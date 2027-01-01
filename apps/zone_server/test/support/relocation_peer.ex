defmodule Aesir.ZoneServer.RelocationPeer do
  @moduledoc "Map worker for holding a relocation reply across an owner timeout."
  use GenServer
  alias Aesir.ZoneServer.Map.Coordinator
  alias Aesir.ZoneServer.MapRegistry

  @impl true
  def init({map, test}) do
    {:ok, _} = Registry.register(MapRegistry, map, nil)
    {:ok, {%Coordinator{map_name: map}, test}}
  end

  @impl true
  def handle_call(msg, from, {state, test}) do
    {:reply, reply, _} = Coordinator.handle_call(msg, from, state)
    send(test, {:committed, self()})

    receive do
      :release -> {:reply, reply, {state, test}}
    end
  end
end
