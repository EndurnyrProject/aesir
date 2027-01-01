defmodule Aesir.ZoneServer.Npc.Transpiler.MovenpcTest do
  use ExUnit.Case, async: false

  alias Aesir.ZoneServer.Npc.Registry
  alias Aesir.ZoneServer.Npc.Transpiler.Codegen
  alias Aesir.ZoneServer.Script.Ctx

  defp generate(body) do
    {:ok, source} =
      Codegen.generate(body, %{
        module: "Aesir.ZoneServer.Npc.GeneratedMover",
        kind: :script,
        source: "mover.txt:1",
        spawns: [%{map: "prontera", x: 1, y: 1, dir: 0, sprite: 58, name: "Mover#2"}],
        functions: %{}
      })

    source
  end

  test "calculated names and optional direction execute once in script order" do
    source =
      generate("""
      set .@n, 2;
      movenpc "Mover#"+.@n+"",96,28,5;
      movenpc "Mover#"+.@n+"",1,1;
      set .@done, 1;
      """)

    refute source =~ "todo("
    assert length(Regex.scan(~r/movenpc\(/, source)) == 2
    [{module, _}] = Code.compile_string(source)

    on_exit(fn ->
      Registry.reload([])
      :persistent_term.erase(Registry)
      :code.delete(module)
      :code.purge(module)
    end)

    Registry.reload([module])
    [{_, p}] = Registry.entries()
    gid = Registry.entity_id(p)
    result = module.on_talk(Ctx.detached(module, gid))
    assert result.vars[:done] == 1
    assert {:ok, {^module, %{x: 1, y: 1, dir: 5}}} = Registry.module_for_unit(gid)
  end

  test "invalid arities and expression use remain unsupported" do
    for body <- [~s(movenpc "Mover",1;), ~s(movenpc "Mover",1,2,3,4;)] do
      assert generate(body) =~ "todo(ctx, :movenpc"
    end

    assert generate("set .@value, movenpc(\"Mover\",1,2);") =~ "Todo.call!"
  end
end
