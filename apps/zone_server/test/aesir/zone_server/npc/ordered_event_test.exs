defmodule Aesir.ZoneServer.Npc.OrderedEventTest do
  use ExUnit.Case, async: false

  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Script.Ctx
  alias Aesir.ZoneServer.Script.Dsl

  defmodule Controller do
    use Aesir.ZoneServer.Npc,
      spawn: [%{map: "prontera", x: 60, y: 60, sprite: 58, name: "Controller"}]

    @impl true
    def on_talk(ctx), do: ctx

    @impl true
    def on_event("OnReset", ctx) do
      ctx = donpcevent(ctx, "Controller::OnStop")
      send(:ordered_event_probe, :reset)
      ctx
    end

    def on_event("OnPause", ctx) do
      ctx = sleep(ctx, 1)
      ctx = on_event("OnStop", ctx)
      send(:ordered_event_probe, :finished)
      ctx
    end

    def on_event("OnCrash", _ctx) do
      send(:ordered_event_probe, :crashing)
      exit(:boom)
    end

    def on_event("OnStop", ctx) do
      send(:ordered_event_probe, {:stopping, self()})

      receive do
        :finish -> ctx
      after
        2_000 -> exit(:not_released)
      end
    end
  end

  setup do
    Aesir.TestProbe.register!(:ordered_event_probe)
    Registry.reload([Controller])
    on_exit(fn -> :persistent_term.erase(Registry) end)
    %{ctx: Ctx.detached(Controller, 1)}
  end

  test "donpcevent waits for nested cleanup before the caller can restart", %{ctx: ctx} do
    caller = Task.async(fn -> Dsl.donpcevent(ctx, "Controller::OnReset") end)
    assert_receive {:stopping, child}

    try do
      assert Task.yield(caller, 50) == nil
      refute_received :reset
    after
      send(child, :finish)
    end

    assert Task.await(caller) == ctx
    assert_received :reset
  end

  test "sleep releases the caller and the detached handler can still finish", %{ctx: ctx} do
    caller = Task.async(fn -> Dsl.donpcevent(ctx, "Controller::OnPause") end)
    assert_receive {:stopping, child}

    try do
      assert Task.await(caller, 500) == ctx
    after
      send(child, :finish)
    end

    assert_receive :finished
  end

  @tag :capture_log
  test "a crashing handler does not take down its caller", %{ctx: ctx} do
    assert Dsl.donpcevent(ctx, "Controller::OnCrash") == ctx
    assert_received :crashing
  end
end
