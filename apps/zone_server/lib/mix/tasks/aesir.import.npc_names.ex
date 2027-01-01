defmodule Mix.Tasks.Aesir.Import.NpcNames do
  @moduledoc """
  After importing scripts, shops or warps, run `mix aesir.import.npc_names ROOT`
  from apps/zone_server with the reference checkout. Append `--check` to verify
  provenance without writing. Uses the standard map list and binary caches.
  """
  use Mix.Task
  alias Aesir.ZoneServer.Db.Layout
  alias Aesir.ZoneServer.Npc.SourceNames
  alias Aesir.ZoneServer.Npc.Transpiler.SourceDiscovery

  @requirements ["compile"]
  @shortdoc "Rebuilds movement aliases and placement conflict order"
  @impl true
  def run(args) do
    {opts, [root]} = OptionParser.parse!(args, strict: [check: :boolean])
    path = Path.expand("../../../priv/npc_transpile/placement_names.json", __DIR__)
    data = Map.new([:renewal, :pre_renewal], &{&1, rows(root, &1)})
    text = Jason.encode!(data, pretty: true) <> "\n"

    if opts[:check] do
      if File.read!(path) != text, do: Mix.raise("stale placement_names.json")
    else
      File.write!(path, text)
    end
  end

  @doc false
  @spec rows(Path.t(), Layout.mode()) :: [list()]
  def rows(root, mode) do
    maps = loaded_maps(root, mode)

    keys =
      for source <- SourceDiscovery.discover_mode!(root, mode),
          line <- File.stream!(source.path),
          key = declaration(line),
          key != nil,
          Map.has_key?(maps, Enum.at(key, 2)),
          do: key

    conflicts = SourceNames.conflicts(keys)

    {rows, _} =
      keys
      |> Enum.with_index()
      |> Enum.map_reduce(MapSet.new(), fn {key, rank}, taken ->
        effective = alias_for(key, maps, taken)
        {[key, rank, effective], MapSet.put(taken, effective)}
      end)

    Enum.filter(rows, fn [key, _, _] -> MapSet.member?(conflicts, key) end)
  end

  defp alias_for([_, name, map, x, y | _], maps, taken) do
    if MapSet.member?(taken, name) do
      Enum.find_value(1..(MapSet.size(taken) + 1), fn i ->
        candidate = "#{i}_#{Map.fetch!(maps, map)}_#{x}_#{y}"
        not MapSet.member?(taken, candidate) && candidate
      end)
    else
      name
    end
  end

  @header ~r/^(?:([\w@]+),(\d+),(\d+)(?:,\d+)?|-)\t+(script|duplicate|(?:cash|item|point|market)?shop|warp2?)(?:\([^\t]*\))?\t+([^\t]+)\t+([^\t\r\n]+)/
  defp declaration(line) do
    case Regex.run(@header, line) do
      [_, map, x, y, type, raw, args] ->
        name = raw |> String.split("::", parts: 2) |> List.last()

        pos =
          if map == "", do: [nil, 0, 0], else: [map, String.to_integer(x), String.to_integer(y)]

        key(type, name, pos, args)

      _ ->
        nil
    end
  end

  defp key("warp" <> _, name, pos, args) do
    case Regex.run(~r/^\d+,\d+,([^,]+),(\d+),(\d+)/, args) do
      [_, dest, x, y] ->
        ["warp", name | pos] ++ [dest, String.to_integer(x), String.to_integer(y)]

      _ ->
        nil
    end
  end

  defp key(type, name, pos, _) when type in ["script", "duplicate"], do: ["script", name | pos]
  defp key(_, name, pos, _), do: ["shop", name | pos]

  defp loaded_maps(root, mode) do
    cached =
      ["db/map_cache.dat", "db/#{Layout.mode_dir(mode)}/map_cache.dat", "db/import/map_cache.dat"]
      |> Enum.map(&Path.join(root, &1))
      |> Enum.filter(&File.regular?/1)
      |> Enum.reduce(MapSet.new(), fn path, names ->
        <<_::64, data::binary>> = File.read!(path)
        cache_names(data, names)
      end)

    indexed =
      for path <- ["db/map_index.txt", "db/import/map_index.txt"],
          file = Path.join(root, path),
          File.regular?(file),
          line <- File.stream!(file),
          [name | _] <- [String.split(line)],
          into: MapSet.new(),
          do: name

    loaded = MapSet.intersection(indexed, cached)

    root
    |> config("conf/map_athena.conf")
    |> Enum.reduce([], &update_maps/2)
    |> Enum.reverse()
    |> Enum.filter(&MapSet.member?(loaded, &1))
    |> Enum.uniq()
    |> Enum.with_index()
    |> Map.new()
    |> Map.put(nil, -1)
  end

  defp config(root, path) do
    file = Path.join(root, path)

    if File.regular?(file) do
      Enum.flat_map(File.stream!(file), fn line ->
        directive(root, line)
      end)
    else
      []
    end
  end

  defp directive(root, line) do
    case String.split(line) do
      ["import:", child | _] ->
        config(root, child)

      [op, name | _] when op in ["map:", "delmap:"] ->
        [{op, String.replace_suffix(name, ".gat", "")}]

      _ ->
        []
    end
  end

  defp update_maps({"map:", map}, names), do: [map | names]
  defp update_maps({"delmap:", "all"}, _), do: []

  defp update_maps({"delmap:", map}, names),
    do: names |> Enum.reverse() |> List.delete(map) |> Enum.reverse()

  defp cache_names(<<>>, names), do: names

  defp cache_names(
         <<name::binary-size(12), _::32, size::little-32, _::binary-size(size), tail::binary>>,
         names
       ),
       do: cache_names(tail, MapSet.put(names, String.trim_trailing(name, <<0>>)))
end
