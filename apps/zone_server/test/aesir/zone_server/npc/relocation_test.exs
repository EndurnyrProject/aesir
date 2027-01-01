defmodule Aesir.ZoneServer.Npc.RelocationTest do
  use ExUnit.Case, async: false
  alias Aesir.ZoneServer.Map.Unit.Contents
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Placement

  defmodule Pair do
    use Aesir.ZoneServer.Npc,
      spawn: [
        %{name: "Mover#1", map: "prontera", x: 10, y: 11, dir: 3, sprite: 10},
        %{name: "Mover#2", map: "prontera", x: 12, y: 13, sprite: 10},
        %{name: "Mover#3", map: "alberta", x: 12, y: 13, sprite: 10}
      ]

    @impl true
    def on_talk(ctx), do: ctx
  end

  setup do
    Registry.reload([Pair])

    on_exit(fn ->
      Placement.reload(maps: [])
      Registry.reload([])
      :persistent_term.erase(Registry)
    end)

    :ok
  end

  test "two moves on one map preserve both updates" do
    {:ok, a} = MoveTarget.resolve("Mover#1")
    {:ok, b} = MoveTarget.resolve("Mover#2")

    tasks =
      for {t, x} <- [{a, 25}, {b, 30}], do: Task.async(fn -> Relocation.move(t, x, 20, 2) end)

    assert Task.await_many(tasks) == [:ok, :ok]
    assert map_size(Relocation.snapshot("prontera")) == 2
    assert {:ok, %{x: 10, y: 11}} = MoveTarget.base(a)
    assert :ok = Relocation.move(a, 10, 11, nil)
    assert {:ok, %{x: 10, y: 11, dir: 2}} = Relocation.current(a)
    assert :ok = Relocation.move(a, 10, 11, 3)
    assert map_size(Relocation.snapshot("prontera")) == 1
    assert {:ok, %{x: 30, y: 20}} = Relocation.current(b)
  end

  test "restart removes only the stopped map's overrides" do
    {:ok, a} = MoveTarget.resolve("Mover#1")
    {:ok, b} = MoveTarget.resolve("Mover#3")
    for t <- [a, b], do: assert(:ok == Relocation.move(t, 25, 30, 1))
    Contents.sweep("prontera")
    assert Relocation.snapshot("prontera") == %{}
    assert {:ok, %{x: 25}} = Relocation.current(b)
    Registry.reload([Pair])
    assert {:ok, %{x: 12}} = Relocation.current(b)
  end

  test "a placed map without a running owner has no local fallback" do
    {:ok, target} = MoveTarget.resolve("Mover#1")
    Placement.reload(config: [], maps: ["prontera"], castle_maps: [])
    assert {:error, :map_unavailable} = Relocation.move(target, 4, 8, nil)
    assert {:error, :map_unavailable} = Relocation.current(target)
  end
end
