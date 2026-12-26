defmodule Mix.Tasks.Aesir.Gen.Constants do
  @shortdoc "Generates rAthena display-constant resolver modules from the C++ headers"
  @moduledoc """
  Parses the rAthena enum blocks and emits compiled atom -> integer resolver
  modules under `mmo/constants/`, so status `Definition`s can reference readable
  atoms and `StatusDisplay` can resolve them to the numeric ids the client
  expects on the wire.

      mix aesir.gen.constants [<rathena_root>]

  `<rathena_root>` defaults to the `:rathena_root` application env of
  `:zone_server`, falling back to `../rathena`. The task reads the enum bodies
  out of `src/map/status.hpp`, `src/map/script.hpp`, `src/map/clif.hpp` and
  `src/map/itemdb.hpp`, transcribing them in full (`sc_type.ex` mirrors every
  `SC_*`) so a referenced atom can never be missing. `ScType` and `ItemGroupId`
  also resolve ids back to names, for scripts that pass a status or an item
  group by number.

  The emitted modules are deterministic (members ordered by integer value) and
  the task is idempotent: re-running produces no git diff. Run only when syncing
  rAthena.

  ## Parsing rules

  For each enum block the parser:

    * drops `//` line comments and `/* */` block comments,
    * honors an explicit `NAME = value` (hex `0x..`, decimal or negative),
    * honors a reference to an earlier member, `NAME = OTHER` or
      `NAME = OTHER + n`; a reference landing on an already used value is an
      alias and adds no key,
    * auto-increments a bare `NAME` from the previous value + 1,
    * resets the running counter at the start of each enum,
    * keys each entry by its name with the per-enum prefix stripped and
      downcased into an atom.
  """
  use Mix.Task

  @specs [
    {"Aesir.ZoneServer.Mmo.Efst", "efst.ex", "src/map/status.hpp", "efst_type", "EFST_",
     "efst_type (EFST_*) display icon ids (the EFST buff/debuff icon bar)."},
    {"Aesir.ZoneServer.Mmo.Opt1", "opt1.ex", "src/map/status.hpp", "e_sc_opt1", "OPT1_",
     "e_sc_opt1 (OPT1_*) single-valued sprite body-state ids."},
    {"Aesir.ZoneServer.Mmo.Opt2", "opt2.ex", "src/map/status.hpp", "e_sc_opt2", "OPT2_",
     "e_sc_opt2 (OPT2_*) sprite health-state bitmask ids."},
    {"Aesir.ZoneServer.Mmo.Opt3", "opt3.ex", "src/map/status.hpp", "e_sc_opt3", "OPT3_",
     "e_sc_opt3 (OPT3_*) sprite virtue bitmask ids."},
    {"Aesir.ZoneServer.Mmo.Option", "option.ex", "src/map/status.hpp", "e_option", "OPTION_",
     "e_option (OPTION_*) sprite effect-state bitmask ids."},
    {"Aesir.ZoneServer.Mmo.EffectId", "effect_id.ex", "src/map/script.hpp", "e_special_effects",
     "EF_", "e_special_effects (EF_*) one-shot special-effect ids."},
    {"Aesir.ZoneServer.Mmo.HatEffectId", "hat_effect_id.ex", "src/map/script.hpp",
     "e_hat_effects", "",
     "e_hat_effects (HAT_EF_*, FOOTPRINT_EF_*) persistent unit effect ids, keyed by full name."},
    {"Aesir.ZoneServer.Mmo.Emotion", "emotion.ex", "src/map/clif.hpp", "emotion_type", "ET_",
     "emotion_type (ET_*) emote/emoticon ids shown as a bubble over an entity."},
    {"Aesir.ZoneServer.Mmo.ScType", "sc_type.ex", "src/map/status.hpp", "sc_type", "SC_",
     "sc_type (SC_*) status change ids, as scripts pass them by number.", names: true},
    {"Aesir.ZoneServer.Mmo.ItemGroupId", "item_group_id.ex", "src/map/itemdb.hpp",
     "e_random_item_group", "IG_",
     "e_random_item_group (IG_*) item group ids, as scripts pass them by number.", names: true}
  ]

  @out_dir Path.join(~w(apps zone_server lib aesir zone_server mmo constants))

  @impl Mix.Task
  def run(args) do
    rathena = List.first(args) || rathena_root()
    File.mkdir_p!(@out_dir)

    Enum.each(@specs, fn spec ->
      {module, file, header, enum, prefix, doc, opts} = with_opts(spec)
      source = File.read!(Path.join(rathena, header))

      case parse_enum(source, enum, prefix) do
        {:ok, members} ->
          out = Path.join(@out_dir, file)
          File.write!(out, render_module(module, doc, members, opts))
          Mix.shell().info("  wrote #{map_size(members)} entries -> #{out}")

        {:error, reason} ->
          Mix.raise("could not parse enum #{enum} from #{header}: #{inspect(reason)}")
      end
    end)
  end

  @doc """
  Extracts the named enum body from `source` and parses its members into an
  atom -> integer map, with `prefix` stripped from each member name.

  Returns `{:error, :enum_not_found}` when the enum block is absent.
  """
  @spec parse_enum(String.t(), String.t(), String.t()) ::
          {:ok, %{atom() => integer()}} | {:error, :enum_not_found}
  def parse_enum(source, enum, prefix) do
    with {:ok, body} <- extract_body(source, enum) do
      members =
        body
        |> strip_comments()
        |> String.split(",")
        |> Enum.reduce({%{}, %{}, -1}, fn entry, {acc, names, prev} ->
          reduce_member(entry, prefix, acc, names, prev)
        end)
        |> elem(0)

      {:ok, members}
    end
  end

  defp with_opts({module, file, header, enum, prefix, doc}),
    do: {module, file, header, enum, prefix, doc, []}

  defp with_opts({_module, _file, _header, _enum, _prefix, _doc, _opts} = spec), do: spec

  @spec rathena_root() :: String.t()
  defp rathena_root do
    Application.get_env(:zone_server, :rathena_root, "../rathena")
  end

  @spec extract_body(String.t(), String.t()) :: {:ok, String.t()} | {:error, :enum_not_found}
  defp extract_body(source, enum) do
    regex = ~r/enum\s+#{Regex.escape(enum)}\b[^{]*\{(.*?)\}\s*;/s

    case Regex.run(regex, source, capture: :all_but_first) do
      [body] -> {:ok, body}
      nil -> {:error, :enum_not_found}
    end
  end

  @spec strip_comments(String.t()) :: String.t()
  defp strip_comments(body) do
    body
    |> String.replace(~r{/\*.*?\*/}s, "")
    |> String.replace(~r{//[^\n]*}, "")
  end

  # `names` maps every member name seen so far (prefixed, as written) to its
  # value, so a later `NAME = OTHER + n` can resolve against it.
  @spec reduce_member(String.t(), String.t(), %{atom() => integer()}, map(), integer()) ::
          {%{atom() => integer()}, map(), integer()}
  defp reduce_member(entry, prefix, acc, names, prev) do
    case parse_member(String.trim(entry), prefix, names) do
      {:ok, name, key, :auto} -> put_member(acc, names, name, key, prev + 1)
      {:ok, name, key, {:ref, value}} -> put_reference(acc, names, name, key, value)
      {:ok, name, key, value} -> put_member(acc, names, name, key, value)
      :skip -> {acc, names, prev}
    end
  end

  defp put_member(acc, names, name, key, value),
    do: {Map.put(acc, key, value), Map.put(names, name, value), value}

  defp put_reference(acc, names, name, key, value) do
    if value in Map.values(acc),
      do: {acc, Map.put(names, name, value), value},
      else: put_member(acc, names, name, key, value)
  end

  @spec parse_member(String.t(), String.t(), map()) ::
          {:ok, String.t(), atom(), integer() | :auto | {:ref, integer()}} | :skip
  defp parse_member("", _prefix, _names), do: :skip

  defp parse_member(entry, prefix, names) do
    case String.split(entry, "=", parts: 2) do
      [name] -> with_name(name, prefix, :auto)
      [name, value] -> with_value(name, prefix, value, names)
    end
  end

  @spec with_value(String.t(), String.t(), String.t(), map()) ::
          {:ok, String.t(), atom(), integer() | {:ref, integer()}} | :skip
  defp with_value(name, prefix, value, names) do
    with {:ok, parsed} <- parse_value(String.trim(value), names) do
      with_name(name, prefix, parsed)
    end
  end

  @spec with_name(String.t(), String.t(), value) :: {:ok, String.t(), atom(), value} | :skip
        when value: integer() | :auto | {:ref, integer()}
  defp with_name(name, prefix, value) do
    name = String.trim(name)

    if String.starts_with?(name, prefix) and Regex.match?(~r/^[A-Z0-9_]+$/, name) do
      key = name |> String.replace_prefix(prefix, "") |> String.downcase() |> String.to_atom()
      {:ok, name, key, value}
    else
      :skip
    end
  end

  @spec parse_value(String.t(), map()) :: {:ok, integer() | {:ref, integer()}} | :skip
  defp parse_value("0x" <> hex, _names), do: {:ok, String.to_integer(hex, 16)}

  defp parse_value(value, names) do
    case Integer.parse(value) do
      {int, ""} -> {:ok, int}
      _ -> parse_reference(value, names)
    end
  end

  defp parse_reference(value, names) do
    case Regex.run(~r/^([A-Z0-9_]+)\s*(?:([+-])\s*(\d+))?$/, value, capture: :all_but_first) do
      [name] -> reference(names, name, 0)
      [name, sign, offset] -> reference(names, name, signed(sign, offset))
      nil -> :skip
    end
  end

  defp reference(names, name, offset) do
    case Map.fetch(names, name) do
      {:ok, base} -> {:ok, {:ref, base + offset}}
      :error -> :skip
    end
  end

  defp signed("-", offset), do: -String.to_integer(offset)
  defp signed(_plus, offset), do: String.to_integer(offset)

  @spec render_module(String.t(), String.t(), %{atom() => integer()}, keyword()) :: String.t()
  defp render_module(module, doc, members, opts) do
    entries =
      members
      |> Enum.sort_by(fn {_key, value} -> value end)
      |> Enum.map_join(",\n", fn {key, value} -> "#{inspect(key)} => #{underscore_int(value)}" end)

    """
    defmodule #{module} do
      @moduledoc \"\"\"
      #{doc}

      Generated by `mix aesir.gen.constants` from the rAthena headers. Do not
      edit by hand; re-run the task to regenerate.
      \"\"\"

      @ids %{#{entries}}

      @doc \"\"\"
      Resolves a constant atom to its rAthena numeric id, or `nil` when unknown.
      \"\"\"
      @spec id(atom()) :: integer() | nil
      def id(atom) when is_atom(atom), do: Map.get(@ids, atom)
    #{if Keyword.get(opts, :names, false), do: names_function(), else: ""}
    end
    """
    |> Code.format_string!()
    |> then(&[&1, ?\n])
    |> IO.iodata_to_binary()
  end

  # Every member value is unique once aliases are dropped, so the reverse map
  # is total over the ids.
  defp names_function do
    """

    @names Map.new(@ids, fn {atom, id} -> {id, atom} end)

    @doc \"\"\"
    Resolves a numeric rAthena id to its constant atom, or `nil` when unknown.
    \"\"\"
    @spec name(integer()) :: atom() | nil
    def name(id) when is_integer(id), do: Map.get(@names, id)
    """
  end

  @spec underscore_int(integer()) :: String.t()
  defp underscore_int(value) when value > -10_000 and value < 10_000, do: Integer.to_string(value)
  defp underscore_int(value) when value < 0, do: "-" <> underscore_int(-value)

  defp underscore_int(value) do
    value
    |> Integer.to_string()
    |> String.reverse()
    |> String.graphemes()
    |> Enum.chunk_every(3)
    |> Enum.map_join("_", &Enum.join/1)
    |> String.reverse()
  end
end
