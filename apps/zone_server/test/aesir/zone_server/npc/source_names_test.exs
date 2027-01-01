defmodule Aesir.ZoneServer.Npc.SourceNamesTest do
  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.Npc.SourceNames
  alias Aesir.ZoneServer.Npc.Warp
  alias Mix.Tasks.Aesir.Import.NpcNames

  @tag :tmp_dir
  test "the first declaration keeps its name and aliases skip occupied names", %{tmp_dir: root} do
    for path <- ~w(npc/re conf db/re), do: File.mkdir_p!(Path.join(root, path))
    write = fn path, data -> File.write!(Path.join(root, path), data) end
    write.("npc/re/scripts_main.conf", "npc: npc/shared.txt\nnpc: npc/re/more.txt\n")
    write.("conf/map_athena.conf", "import: conf/maps_athena.conf\n")

    write.(
      "conf/maps_athena.conf",
      "map: unknown\nmap: missing\nmap: town\nmap: town\nmap: field\n"
    )

    write.("db/map_index.txt", "missing 7\ntown 30\nfield 42\n")
    header = <<0::32, 1::little-16, 0::16>>

    cell = fn name ->
      <<String.pad_trailing(name, 12, <<0>>)::binary, 10::little-16, 10::little-16, 0::32>>
    end

    write.("db/map_cache.dat", [header, cell.("town")])
    write.("db/re/map_cache.dat", [header, cell.("field")])

    write.(
      "npc/shared.txt",
      "town,2,2,0\tscript\tName::Door#1\t1,{ end; }\ntown,3,3,0\tshop\t1_1_4_5\t1,501:5\n"
    )

    line = "field,4,5,0\twarp\tDoor#1\t1,1,town,8,9\n"
    write.("npc/re/more.txt", [line, line])
    rows = NpcNames.rows(root, :renewal)
    warp = %Warp{id: "Door#1", map: "field", x: 4, y: 5, to_map: "town", to_x: 8, to_y: 9}

    assert [{^warp, a, "2_1_4_5"}, {^warp, b, "3_1_4_5"}] =
             SourceNames.annotate_rows(rows, :warp, [warp, warp])

    assert a < b
    assert [_, _, "Door#1"] = hd(rows)
  end

  test "a conflicting name without provenance cannot pick a winner" do
    warp = %Warp{id: "Unknown#1", map: "field", x: 4, y: 5, to_map: "town", to_x: 8, to_y: 9}

    assert_raise ArgumentError, ~r/missing provenance/, fn ->
      SourceNames.annotate(:renewal, :warp, [warp, warp])
    end
  end
end
