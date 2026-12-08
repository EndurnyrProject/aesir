defmodule Aesir.ZoneServer.Npc.ContentSpawnRequiredTest do
  use ExUnit.Case, async: true

  test "a content NPC with no spawn entry fails to compile" do
    source = """
    defmodule Aesir.ZoneServer.Content.Npc.SpawnRequiredProbe do
      use Aesir.ZoneServer.Npc, spawn: []
      def on_talk(ctx), do: ctx
    end
    """

    assert_raise ArgumentError, ~r/needs at least one spawn: entry/, fn ->
      Code.compile_string(source)
    end
  end
end
