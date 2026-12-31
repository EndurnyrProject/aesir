defmodule Mix.Tasks.Aesir.Import.PortalAccess do
  @moduledoc """
  Imports the selected mode's memo-map flags, job-entry restrictions and account permissions.

      mix aesir.import.portal_access <rathena_root> [--mode re|pre-re]

  Only the portal-required map flags are imported. Enabled NPC configuration
  graphs are traversed in load order, including their map-flag overrides.
  """
  @shortdoc "Imports mode-scoped Warp Portal access data"
  use Mix.Task

  @requirements ["compile"]

  import Bitwise

  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Mix.Tasks.Aesir.Import

  @permission_flags ~w(any_warp can_trade can_trade_bounded trade_unconditional disable_pvm disable_pvp all_commands)

  @impl Mix.Task
  def run(args) do
    {root, mode} = Import.parse!(args)
    output = Import.path("portal_access.yml", mode)
    data = build(root, mode)
    File.mkdir_p!(Path.dirname(output))
    File.write!(output, Ymlr.Encode.to_s!(data))
    Mix.shell().info("Portal access -> #{output}")
  end

  @doc "Builds access data from a source checkout without writing output."
  @spec build(Path.t(), :renewal | :pre_renewal) :: map()
  def build(root, mode) do
    dir = if mode == :renewal, do: "re", else: "pre-re"
    {files, _seen} = discover(root, "npc/#{dir}/scripts_main.conf", MapSet.new())
    maps = Enum.reduce(files, %{}, &map_flags(&1, root, &2))
    groups = groups(root, "conf/groups.yml", %{})

    %{
      "maps" => maps,
      "jobs" => job_restrictions(Path.join([root, "db", dir, "job_noenter_map.txt"])),
      "groups" => project_groups(groups)
    }
  end

  defp discover(root, path, seen) do
    if MapSet.member?(seen, path) do
      {[], seen}
    else
      discover_file(root, path, MapSet.put(seen, path))
    end
  end

  defp discover_file(root, path, seen) do
    root
    |> Path.join(path)
    |> File.read!()
    |> String.split("\n")
    |> Enum.reduce({[], seen}, fn line, {files, seen} ->
      case Regex.run(~r/^\s*(import|npc):\s*(\S+)/, line) do
        [_, "import", imported] ->
          {added, seen} = discover(root, imported, seen)
          {files ++ added, seen}

        [_, "npc", source] ->
          {files ++ [source], seen}

        _ ->
          {files, seen}
      end
    end)
  end

  defp map_flags(path, root, maps) do
    root
    |> Path.join(path)
    |> File.read!()
    |> String.split("\n")
    |> Enum.reduce(maps, fn line, maps ->
      case Regex.run(
             ~r/^([^\s\/]+)\s+mapflag\s+(nomemo|nowarpto|gvg_te|gvg_te_castle|restricted)(?:\s+(\S+))?/,
             line
           ) do
        [_, map, "restricted", value] ->
          zone = 1 <<< (String.to_integer(value) + 4)

          add_zone(maps, map, zone)

        [_, map, flag | values] ->
          value = values != ["off"]
          Map.update(maps, map, %{flag => value}, &Map.put(&1, flag, value))

        _ ->
          maps
      end
    end)
  end

  defp add_zone(maps, map, zone),
    do:
      Map.update(
        maps,
        map,
        %{"zone" => zone},
        &Map.update(&1, "zone", zone, fn old -> old ||| zone end)
      )

  defp job_restrictions(path) do
    path
    |> File.read!()
    |> String.split("\n")
    |> Enum.reduce(%{}, fn line, jobs ->
      case Regex.run(~r/^\s*(JOB_\w+|\d+)\s*,\s*(\d+)\s*,\s*(\d+)/, line) do
        [_, job, zone, level] ->
          id = job_id!(job)

          Map.put(jobs, to_string(id), %{
            "zone" => String.to_integer(zone),
            "group_level" => String.to_integer(level)
          })

        _ ->
          jobs
      end
    end)
  end

  defp job_id!("JOB_" <> name) do
    name = String.downcase(name)

    Enum.find(AvailableJobs.ids(), fn id ->
      {:ok, atom} = AvailableJobs.job_id_to_name(id)
      Atom.to_string(atom) == name
    end) || raise ArgumentError, "unknown job #{name}"
  end

  defp job_id!(number), do: String.to_integer(number)

  defp groups(root, path, previous) do
    data = YamlElixir.read_from_file!(Path.join(root, path), maps_as_keywords: true)
    merged = Enum.reduce(ordered_value(data, "Body", []), previous, &merge_group/2)
    imports = data |> ordered_value("Footer", []) |> ordered_value("Imports", [])

    Enum.reduce(imports, merged, fn row, acc ->
      imported = ordered_value(row, "Path", nil)

      if File.regular?(Path.join(root, imported)),
        do: groups(root, imported, acc),
        else: acc
    end)
  end

  defp merge_group(row, groups) do
    attrs = Map.new(row)
    id = Map.fetch!(attrs, "Id")
    previous = Map.get(groups, id, %{})
    inheritance = merge_flags(previous, attrs, "Inherit", &Function.identity/1)
    permissions = apply_permissions(Map.get(attrs, "Permissions", []), previous)

    group =
      previous
      |> Map.merge(attrs)
      |> Map.put("Inherit", inheritance)
      |> Map.put("Commands", merge_flags(previous, attrs, "Commands", &command_name/1))
      |> Map.put("CharCommands", merge_flags(previous, attrs, "CharCommands", &command_name/1))
      |> Map.put("Permissions", permissions)

    Map.put(groups, id, group)
  end

  defp apply_permissions(ordered, previous) do
    ordered
    |> Enum.reverse()
    |> Enum.reduce(Map.get(previous, "Permissions", %{}), fn
      {"all_permission", allowed}, _flags when is_boolean(allowed) ->
        Map.new(@permission_flags, &{&1, allowed})

      {permission, allowed}, flags when permission in @permission_flags and is_boolean(allowed) ->
        Map.put(flags, permission, allowed)

      {permission, _value}, _flags
      when permission == "all_permission" or permission in @permission_flags ->
        raise ArgumentError, "group permission #{permission} must be boolean"

      _other, flags ->
        flags
    end)
  end

  defp ordered_value(fields, key, default) do
    case List.keyfind(fields, key, 0) do
      {^key, value} -> value
      nil -> default
    end
  end

  defp command_name("battleignore"), do: "monsterignore"
  defp command_name("mapmove"), do: "warp"
  defp command_name("char_block"), do: "block"
  defp command_name("char_unblock"), do: "unblock"
  defp command_name("mapannounce"), do: "localbroadcast"
  defp command_name("discharge"), do: "unjail"
  defp command_name(name), do: name

  defp merge_flags(previous, attrs, key, normalize) do
    attrs
    |> Map.get(key, [])
    |> Enum.reverse()
    |> Enum.reduce(Map.get(previous, key, %{}), fn {name, enabled}, acc ->
      unless is_boolean(enabled), do: raise(ArgumentError, "#{key}.#{name} must be boolean")
      Map.put(acc, normalize.(String.downcase(name)), enabled)
    end)
  end

  defp project_groups(groups) do
    defaults =
      YamlElixir.read_from_file!(Application.app_dir(:zone_server, "priv/db/gm_defaults.yml"))

    by_name = Map.new(groups, fn {id, group} -> {String.downcase(group["Name"]), id} end)

    if map_size(groups) != map_size(by_name), do: raise(ArgumentError, "ambiguous group names")

    Map.new(groups, fn {id, group} ->
      unless is_boolean(Map.get(group, "LogCommands", false)),
        do: raise(ArgumentError, "group #{id} LogCommands must be boolean")

      lineage = ancestors(id, groups, by_name, [])

      flags =
        Map.new(@permission_flags, fn key ->
          {key, Enum.any?(lineage, &(&1["Permissions"][key] == true))}
        end)

      {to_string(id),
       Map.merge(flags, %{
         "name" => group["Name"],
         "level" => Map.get(group, "Level", 0),
         "log_commands" => Map.get(group, "LogCommands", false),
         "commands" => grants(lineage, "Commands", defaults),
         "char_commands" => grants(lineage, "CharCommands", %{})
       })}
    end)
  end

  defp ancestors(id, groups, names, seen) do
    if id in seen, do: raise(ArgumentError, "group inheritance cycle at #{id}")
    group = Map.fetch!(groups, id)

    parents =
      for {name, true} <- group["Inherit"] do
        names[name] || raise(ArgumentError, "group #{id} inherits unknown group #{name}")
      end

    [group | Enum.flat_map(parents, &ancestors(&1, groups, names, [id | seen]))]
  end

  defp grants(lineage, key, defaults) do
    for group <- lineage, reduce: MapSet.new() do
      acc ->
        name = group["Name"]

        base =
          case defaults[to_string(group["Id"])] do
            %{"name" => ^name, "commands" => commands} -> Map.new(commands, &{&1, true})
            _ -> %{}
          end

        for {command, true} <- Map.merge(base, group[key]), into: acc, do: command
    end
    |> Enum.sort()
  end
end
