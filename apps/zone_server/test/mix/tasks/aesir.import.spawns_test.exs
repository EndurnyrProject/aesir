defmodule Mix.Tasks.Aesir.Import.SpawnsTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Aesir.Import.Spawns

  alias Aesir.ZoneServer.Map.MapData

  test "only a blocked fixed cell falls back to map-wide placement" do
    terrain = MapData.new("field", 10, 10) |> MapData.set_cell(3, 4, 1)
    fixed = %{"x" => 3, "y" => 4, "xs" => 0, "ys" => 0}
    nearby = %{fixed | "x" => 4}
    area = %{fixed | "xs" => 3, "ys" => 3}

    assert Spawns.place(terrain, fixed) == {:ok, %{"x" => 0, "y" => 0, "xs" => 0, "ys" => 0}}
    assert Spawns.place(terrain, nearby) == {:ok, nearby}
    assert Spawns.place(terrain, area) == {:ok, area}
    assert Spawns.place(terrain, %{fixed | "x" => 10}) == {:error, :out_of_bounds}
  end

  @tag :tmp_dir
  test "reads static spawns once from every script enabled for the selected mode", %{
    tmp_dir: root
  } do
    for mode <- ~w(pre-re re) do
      File.mkdir_p!(Path.join([root, "npc", mode]))

      File.write!(Path.join([root, "npc", mode, "scripts_main.conf"]), """
      import: npc/jobs.conf
      npc: npc/#{mode}/field.txt
      // npc: npc/disabled.txt
      """)
    end

    File.write!(Path.join(root, "npc/jobs.conf"), "npc: npc/job.txt\nnpc: npc/job.txt\n")
    File.write!(Path.join(root, "npc/job.txt"), "training,0,0\tmonster\tPoring\t1002,10\n")
    File.write!(Path.join(root, "npc/pre-re/field.txt"), "field\tmonster\tDrops\t1113,2\n")
    File.write!(Path.join(root, "npc/re/field.txt"), "field\tmonster\tLittle Poring\t2398,30\n")

    assert spawn_ids(root, :pre_renewal) == [1002, 1113]
    assert spawn_ids(root, :renewal) == [1002, 2398]
  end

  defp spawn_ids(root, mode) do
    {_files, rows, []} = Spawns.read_sources!(root, mode)
    Enum.map(rows, fn %{"spawns" => [%{"mob" => id}]} -> id end)
  end
end
