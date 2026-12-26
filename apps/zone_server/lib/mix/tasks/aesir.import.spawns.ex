defmodule Mix.Tasks.Aesir.Import.Spawns do
  @shortdoc "Imports selected rAthena mob spawns into mode-scoped YAML"
  @moduledoc """
  Converts static spawns from all scripts enabled for the selected mode into
  `apps/zone_server/priv/db/<mode>/spawns/*.yml`.

      mix aesir.import.spawns [<rathena_root>] [--mode re|pre-re]

  `<rathena_root>` defaults to `../rathena`. Both `monster` and `boss_monster`
  lines are imported. Every spawn is checked against
  the live `maps.mcache` and `Mobs`. Unknown maps, unknown mob ids and invalid
  coordinates are skipped. Blocked fixed cells fall back to map-wide placement.
  The run reports map and spawn counts and any skipped rows by reason.
  """
  use Mix.Task

  @requirements ["compile"]

  alias Mix.Tasks.Aesir.Import

  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.Map.MapCache
  alias Aesir.ZoneServer.Map.MapData
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobManagement.Spawns.Importer
  alias Aesir.ZoneServer.Npc.Transpiler.SourceDiscovery

  @impl Mix.Task
  def run(args) do
    {rathena, mode} = Import.parse!(args)
    Application.put_env(:commons, :game_mode, mode)
    out_dir = Import.path("spawns", mode)
    boot_map_cache!()

    {files, parsed, errors} = read_sources!(rathena, mode)
    Enum.each(errors, fn {file, line, reason} -> report_error(file, line, reason) end)

    spawns = Enum.map(parsed, &resolve_mob/1)
    classified = Enum.map(spawns, &classify/1)
    kept = for {spawn, nil} <- classified, do: spawn
    skipped = for {spawn, reason} <- classified, not is_nil(reason), do: {spawn, reason}

    write!(kept, out_dir)
    report(files, spawns, kept, skipped, errors, out_dir)
  end

  @spec boot_map_cache!() :: :ok
  defp boot_map_cache! do
    :ets.new(:map_cache, [:set, :public, :named_table, read_concurrency: true])
    MapCache.init()
  end

  @doc "Reads the enabled scripts and returns their paths, static spawns and parse errors."
  @spec read_sources!(Path.t(), Layout.mode()) ::
          {[Path.t()], [Importer.spawn_map()], [{Path.t(), pos_integer(), term()}]}
  def read_sources!(rathena, mode) do
    files = Enum.map(SourceDiscovery.discover_mode!(rathena, mode), & &1.path)

    {parsed, errors} =
      Enum.flat_map_reduce(files, [], fn file, errors ->
        {spawns, file_errors} = parse_file(file)
        {spawns, errors ++ file_errors}
      end)

    {files, parsed, errors}
  end

  @spec parse_file(Path.t()) :: {[Importer.spawn_map()], [{Path.t(), pos_integer(), term()}]}
  defp parse_file(file) do
    file
    |> File.read!()
    |> then(&:binary.split(&1, "\n", [:global]))
    |> Enum.with_index(1)
    |> Enum.reduce({[], []}, fn {line, number}, {spawns, errors} ->
      case Importer.parse_line(line) do
        {:ok, spawn} -> {[spawn | spawns], errors}
        :skip -> {spawns, errors}
        {:error, reason} -> {spawns, [{file, number, reason} | errors]}
      end
    end)
    |> then(fn {spawns, errors} -> {Enum.reverse(spawns), Enum.reverse(errors)} end)
  end

  @spec resolve_mob(Importer.spawn_map()) :: Importer.spawn_map()
  defp resolve_mob(%{"spawns" => [%{"mob" => mob} = spawn]} = spawn_map) when is_binary(mob) do
    resolved =
      case Mobs.by_name(mob) do
        {:ok, %{id: id}} -> id
        :error -> mob
      end

    %{spawn_map | "spawns" => [%{spawn | "mob" => resolved}]}
  end

  defp resolve_mob(spawn_map), do: spawn_map

  @spec classify(Importer.spawn_map()) :: {Importer.spawn_map(), atom() | nil}
  defp classify(%{"map" => map, "spawns" => [%{"mob" => mob, "area" => area} = row]} = spawn) do
    with {:ok, terrain} <- MapCache.get(map),
         true <- mob_known?(mob),
         {:ok, area} <- place(terrain, area) do
      {%{spawn | "spawns" => [%{row | "area" => area}]}, nil}
    else
      {:error, :not_found} -> {spawn, :unknown_map}
      false -> {spawn, :unknown_mob}
      {:error, reason} -> {spawn, reason}
    end
  end

  @doc "Uses map-wide placement when the only possible spawn cell is blocked."
  @spec place(MapData.t(), map()) :: {:ok, map()} | {:error, :out_of_bounds}
  def place(terrain, %{"x" => x, "y" => y, "xs" => xs, "ys" => ys} = area) do
    fixed = fixed_axis?(x, xs) and fixed_axis?(y, ys)

    cond do
      is_nil(MapData.get_cell(terrain, x, y)) ->
        {:error, :out_of_bounds}

      fixed and not MapData.walkable?(terrain, x, y) ->
        {:ok, %{"x" => 0, "y" => 0, "xs" => 0, "ys" => 0}}

      true ->
        {:ok, area}
    end
  end

  defp fixed_axis?(coordinate, span), do: span == 1 or (span == 0 and coordinate > 0)

  @spec mob_known?(integer() | String.t()) :: boolean()
  defp mob_known?(mob) when is_integer(mob), do: match?({:ok, _}, Mobs.by_id(mob))
  defp mob_known?(_mob), do: false

  @spec write!([Importer.spawn_map()], Path.t()) :: :ok
  defp write!(kept, out_dir) do
    File.mkdir_p!(out_dir)
    clear_existing!(out_dir)

    kept
    |> Enum.group_by(& &1["map"])
    |> Enum.each(fn {map, spawn_maps} ->
      spawns = Enum.flat_map(spawn_maps, & &1["spawns"])
      entry = [%{"map" => map, "spawns" => spawns}]
      File.write!(Path.join(out_dir, "#{map}.yml"), Ymlr.document!(entry))
    end)
  end

  @spec clear_existing!(Path.t()) :: :ok
  defp clear_existing!(out_dir) do
    File.rm_rf!(Path.join(out_dir, ".cache"))
    out_dir |> Path.join("*.yml") |> Path.wildcard() |> Enum.each(&File.rm!/1)
    :ok
  end

  @spec report(
          [Path.t()],
          [Importer.spawn_map()],
          [Importer.spawn_map()],
          skipped,
          errors,
          Path.t()
        ) :: :ok
        when skipped: [{Importer.spawn_map(), atom()}],
             errors: [{Path.t(), pos_integer(), term()}]
  defp report(files, spawns, kept, skipped, errors, out_dir) do
    maps = kept |> Enum.map(& &1["map"]) |> Enum.uniq() |> length()
    Mix.shell().info("spawns: parsed #{length(spawns)} from #{length(files)} files")
    Mix.shell().info("  wrote #{length(kept)} across #{maps} maps -> #{out_dir}")

    report_boss_density(kept)

    unless skipped == [] do
      freq = skipped |> Enum.map(fn {_spawn, reason} -> reason end) |> Enum.frequencies()
      Mix.shell().info("  skipped #{length(skipped)} to keep boot safe: #{inspect(freq)}")
    end

    unless errors == [] do
      Mix.shell().error("  #{length(errors)} malformed lines (listed above)")
    end

    :ok
  end

  # `boss_monster` spawn lines are worth calling out on every import: they are
  # the entries that roll respawn variance and persist their respawn deadline,
  # so a sudden change in their number after a rAthena sync is worth a look.
  @spec report_boss_density([Importer.spawn_map()]) :: :ok
  defp report_boss_density(kept) do
    boss_spawns = Enum.filter(kept, &match?(%{"spawns" => [%{"boss" => true} | _]}, &1))
    maps = boss_spawns |> Enum.map(& &1["map"]) |> Enum.uniq() |> length()

    Mix.shell().info("  #{length(boss_spawns)} boss_monster spawns across #{maps} maps")
  end

  @spec report_error(Path.t(), pos_integer(), term()) :: :ok
  defp report_error(file, line, reason) do
    Mix.shell().error("  malformed #{file}:#{line} #{inspect(reason)}")
  end
end
