defmodule Aesir.ZoneServer.Script.MovenpcTest do
  use ExUnit.Case, async: false
  import ExUnit.CaptureLog
  alias Aesir.ZoneServer.Npc.MoveTarget
  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Relocation
  alias Aesir.ZoneServer.Npc.Session
  alias Aesir.ZoneServer.Npc.Shops
  alias Aesir.ZoneServer.Npc.Warps
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl

  defmodule Pair do
    use Aesir.ZoneServer.Npc,
      spawn: [
        %{name: "Runner#1", map: "prontera", x: 1, y: 2, sprite: 10},
        %{name: "Runner#2", map: "prontera", x: 3, y: 4, sprite: 10},
        %{name: "Floating#run"}
      ]

    @impl true
    def on_talk(ctx), do: ctx
  end

  setup do
    Registry.reload([Pair])

    on_exit(fn ->
      Registry.reload([])
      :persistent_term.erase(Registry)
    end)

    {:ok, {_, gid, _} = target} = MoveTarget.resolve("Runner#1")
    %{ctx: Ctx.detached(Pair, gid), target: target}
  end

  test "a detached command moves one duplicate and reads back its position", %{
    ctx: ctx,
    target: target
  } do
    pid = Session.ensure_started(ctx.npc_gid)
    Dsl.disablenpc(ctx, "Runner#1")
    assert ^ctx = ctx |> Dsl.movenpc("Runner#1", 10, 11, 10) |> Dsl.movenpc("Runner#1", 12, 13)
    assert Dsl.getmapxy(ctx, :npc) == {"prontera", 12, 13}
    assert Dsl.getmapxy(ctx, :npc, "Runner#2") == {"prontera", 3, 4}
    assert {:ok, %{dir: 2}} = Relocation.current(target)
    assert Session.hidden?(ctx.npc_gid)
    assert Session.ensure_started(ctx.npc_gid) == pid
  end

  test "a missing name logs and the next statement runs", %{ctx: ctx} do
    log =
      capture_log(fn ->
        assert ^ctx =
                 ctx |> Dsl.movenpc("missing#runner", 15, 16) |> Dsl.movenpc("Runner#1", 20, 21)
      end)

    assert log =~ "NPC with ID 'missing#runner' was not found"
    assert Dsl.getmapxy(ctx, :npc) == {"prontera", 20, 21}
    failed = %{ctx | status: {:error, :earlier}}
    assert ^failed = Dsl.movenpc(failed, "Runner#1", 22, 23)
    assert Dsl.getmapxy(ctx, :npc) == {"prontera", 20, 21}
    assert capture_log(fn -> Dsl.movenpc(ctx, "Floating#run", 22, 23, 5) end) =~ "map_unavailable"
    {:ok, _} = Elixir.Registry.register(Aesir.ZoneServer.MapRegistry, {:unit, "@world"}, nil)
    assert ^ctx = Dsl.movenpc(ctx, "Floating#run", 22, 23, 5)
    assert {:ok, t} = MoveTarget.resolve("Floating#run")
    assert {:ok, %{map: nil, dir: 5}} = Relocation.current(t)
    Elixir.Registry.unregister(Aesir.ZoneServer.MapRegistry, {:unit, "@world"})
  end

  test "shops and entrances move by name", %{ctx: ctx} do
    shop = %Aesir.ZoneServer.Npc.Shop{
      id: "Shop#move",
      map: "prontera",
      x: 3,
      y: 4,
      dir: 2,
      sprite: 85
    }

    warp = %Aesir.ZoneServer.Npc.Warp{
      id: "Gate#move",
      map: "prontera",
      x: 5,
      y: 6,
      to_map: "alberta",
      to_x: 1,
      to_y: 1
    }

    for {catalog, p} <- [{Shops, shop}, {Warps, warp}] do
      old = :persistent_term.get(catalog, nil)

      on_exit(fn ->
        if old, do: :persistent_term.put(catalog, old), else: :persistent_term.erase(catalog)
      end)

      :persistent_term.put(catalog, %{by_map: %{"prontera" => [p]}})
      name = p.id
      assert {:ok, t} = MoveTarget.resolve(name)
      assert ^ctx = Dsl.movenpc(ctx, name, 21, 22)
      assert {:ok, %{x: 21, y: 22}} = Relocation.current(t)
    end
  end
end
