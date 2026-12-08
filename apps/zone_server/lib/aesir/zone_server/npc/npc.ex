defmodule Aesir.ZoneServer.Npc do
  @moduledoc """
  The single entry point for declaring a bespoke NPC.

  An NPC is one module that does `use Aesir.ZoneServer.Npc, spawn: [...]` once,
  passing its co-located placement(s), and implements the interaction entry
  point `on_talk/1`. Shaped after `use Aesir.ZoneServer.Mmo.Skill`:

    * injects `@behaviour Aesir.ZoneServer.Npc`;
    * `import`s `Aesir.ZoneServer.Script.Dsl` so dialog/economy/inventory
      primitives (`mes`/`select`/…) resolve as real functions;
    * records the raw `spawn:` placements and, through a `@before_compile`
      hook, publishes a generated `npc_id/0` and a `spawn/0` returning the
      placements normalized into `Aesir.ZoneServer.Npc.Placement` structs.

  Each spawn entry may also declare `unique_name` (defaults to `name` when
  omitted; used for `donpcevent`-style targeting), `hidden_name` (the part of
  the script's name after `#`, needed only when `unique_name` does not carry it;
  see `Aesir.ZoneServer.Npc.Placement`) and `trigger: {xs, ys}`
  (touch-area half-extents around the cell; omit for no touch area), and
  `state` (`:disabled`, `:hidden` or `:cloaked`, the view state the NPC starts
  in; see `t:Aesir.ZoneServer.Npc.Placement.state/0`). A spawn
  entry with a negative `sprite` declares an invisible event NPC: it is
  registered and its touch area and events work, but no client ever sees it
  and it cannot be clicked.

  A spawn entry without `map` declares a floating NPC, rAthena's `-` script or
  duplicate: `%{name: "Red Alarm On#1-2"}`. It accepts only `name`,
  `unique_name`, `hidden_name`, `scope` and `state`; it sits on no map but is registered by id and
  name, so its events, timers and `OnInit` run (see
  `Aesir.ZoneServer.Npc.Placement`).

  NPCs may also implement `on_event/2`, the uniform handler for rAthena-style
  event labels (`on_event("OnTouch", ctx)`, `on_event("OnTimer5000", ctx)`,
  `on_event("OnInit", ctx)`, ...). The same `@before_compile` hook derives
  `events/0` from the literal string heads of the module's `on_event/2`
  clauses, in clause order, deduped; a clause head that isn't a literal
  string fails compilation. If the module defines `events/0` itself, that
  definition is kept and derivation is skipped.

  NPC modules **depend on** the engine; nothing depends on them at compile
  time, so editing one is a one-file recompile and the registry discovers them
  at boot by scanning loaded modules (see `Aesir.ZoneServer.Npc.Registry`).

  ## Example

      defmodule Aesir.ZoneServer.Content.Npc.Morocc.TurbanThief do
        use Aesir.ZoneServer.Npc,
          spawn: [%{map: "morocc", x: 208, y: 90, dir: 6, sprite: 58, name: "Turban Thief"}]

        @impl true
        def on_talk(ctx) do
          ctx |> mes("Hello!") |> close()
        end
      end
  """

  alias Aesir.ZoneServer.Npc.ContentScope
  alias Aesir.ZoneServer.Npc.Placement
  alias Aesir.ZoneServer.Script.Ctx

  @typedoc "A stable atom identifying the NPC module, derived from its module name."
  @type npc_id :: atom()

  @doc "Returns the NPC's stable id. Macro-provided."
  @callback npc_id() :: npc_id()

  @doc "Returns the NPC's co-located placements. Macro-provided."
  @callback spawn() :: [Placement.t()]

  @doc "Returns the NPC body's content scope. Macro-provided."
  @callback content_scope() :: ContentScope.t()

  @doc "Runs when a player talks to the NPC; the interaction entry point."
  @callback on_talk(Ctx.t()) :: any()

  @doc "Runs once at NPC initialization. Optional."
  @callback on_init(args :: any()) :: any()

  @doc "The guild whose emblem the NPC displays; 0 for none. Optional."
  @callback guild_id(Placement.t()) :: non_neg_integer()

  @doc """
  Runs when an rAthena-style event label fires (`OnTouch`, `OnTimerNNNN`,
  `OnInit`, ...). Optional.
  """
  @callback on_event(label :: String.t(), Ctx.t()) :: any()

  @doc """
  Returns the literal event labels handled by `on_event/2`. Macro-derived
  from the clause heads; overridable.
  """
  @callback events() :: [String.t()]

  @optional_callbacks on_init: 1, on_event: 2, guild_id: 1

  defmacro __using__(opts) do
    scope = opts |> Keyword.get(:scope, :shared) |> validate_content_scope!(:body)

    quote bind_quoted: [opts: opts, scope: scope] do
      @behaviour Aesir.ZoneServer.Npc
      @before_compile Aesir.ZoneServer.Npc

      import Aesir.ZoneServer.Script.Dsl

      @npc_content_scope scope
      @npc_spawn Keyword.get(opts, :spawn, [])
    end
  end

  defmacro __before_compile__(env) do
    mod = env.module
    raw_spawn = Module.get_attribute(mod, :npc_spawn) || []

    if raw_spawn == [] and
         match?(["Aesir", "ZoneServer", "Content", "Npc" | _], Module.split(mod)),
       do: raise(ArgumentError, "#{inspect(mod)} needs at least one spawn: entry")

    scope = Module.get_attribute(mod, :npc_content_scope)
    placements = Macro.escape(Enum.map(raw_spawn, &to_placement!(&1, scope)))
    id = derive_npc_id(mod)

    events_ast =
      unless Module.defines?(mod, {:events, 0}) do
        events = derive_events!(mod, env.file)

        quote do
          @impl Aesir.ZoneServer.Npc
          def events, do: unquote(events)
        end
      end

    quote do
      @impl Aesir.ZoneServer.Npc
      def npc_id, do: unquote(id)

      @impl Aesir.ZoneServer.Npc
      def spawn, do: unquote(placements)

      @impl Aesir.ZoneServer.Npc
      def content_scope, do: unquote(scope)

      unquote(events_ast)
    end
  end

  @floating_keys [:name, :unique_name, :hidden_name, :scope, :state]

  @typep spawn_attrs :: %{
           required(:map) => String.t(),
           required(:x) => non_neg_integer(),
           required(:y) => non_neg_integer(),
           required(:sprite) => integer(),
           optional(:dir) => non_neg_integer(),
           optional(:name) => String.t(),
           optional(:unique_name) => String.t(),
           optional(:hidden_name) => String.t(),
           optional(:scope) => ContentScope.t(),
           optional(:trigger) => Placement.trigger() | nil,
           optional(:state) => Placement.state()
         }

  @typep floating_attrs :: %{
           optional(:name) => String.t(),
           optional(:unique_name) => String.t(),
           optional(:hidden_name) => String.t(),
           optional(:scope) => ContentScope.t(),
           optional(:state) => Placement.state()
         }

  @spec to_placement!(spawn_attrs() | floating_attrs(), ContentScope.t()) :: Placement.t()
  defp to_placement!(entry, body_scope) when not is_map_key(entry, :map) do
    case Map.keys(entry) -- @floating_keys do
      [] ->
        name = Map.get(entry, :name, "")
        unique_name = Map.get(entry, :unique_name, name)

        %Placement{
          map: nil,
          x: 0,
          y: 0,
          sprite: -1,
          name: name,
          unique_name: unique_name,
          hidden_name: hidden_name(entry, name, unique_name),
          scope: entry |> Map.get(:scope, body_scope) |> validate_content_scope!(:placement),
          state: validate_state!(Map.get(entry, :state))
        }

      extra ->
        raise ArgumentError,
              "floating npc spawn (no :map) only accepts #{inspect(@floating_keys)}, " <>
                "got: #{inspect(extra)}"
    end
  end

  defp to_placement!(entry, body_scope) do
    name = Map.get(entry, :name, "")
    unique_name = Map.get(entry, :unique_name, name)

    %Placement{
      map: Map.fetch!(entry, :map),
      x: Map.fetch!(entry, :x),
      y: Map.fetch!(entry, :y),
      dir: Map.get(entry, :dir, 0),
      sprite: Map.fetch!(entry, :sprite),
      name: name,
      unique_name: unique_name,
      hidden_name: hidden_name(entry, name, unique_name),
      trigger: validate_trigger!(Map.get(entry, :trigger)),
      scope: entry |> Map.get(:scope, body_scope) |> validate_content_scope!(:placement),
      state: validate_state!(Map.get(entry, :state))
    }
  end

  @spec validate_content_scope!(term(), :body | :placement) :: ContentScope.t()
  defp validate_content_scope!(scope, _kind) when scope in [:shared, :renewal, :pre_renewal],
    do: scope

  defp validate_content_scope!(scope, kind) do
    raise ArgumentError,
          "npc #{kind} content scope must be :shared, :renewal, or :pre_renewal, got: #{inspect(scope)}"
  end

  # A `unique_name` of `"<name>#<hidden>"` is the whole script name, so it
  # carries the hidden part; any other needs `hidden_name` declared.
  @spec hidden_name(map(), String.t(), String.t()) :: String.t() | nil
  defp hidden_name(%{hidden_name: hidden}, _name, _unique_name) when is_binary(hidden),
    do: hidden

  defp hidden_name(_entry, name, unique_name) do
    case String.split(unique_name, "#", parts: 2) do
      [^name, hidden] -> hidden
      _no_fragment -> nil
    end
  end

  @spec validate_state!(term()) :: Placement.state() | nil
  defp validate_state!(state) when state in [nil, :disabled, :hidden, :cloaked], do: state

  defp validate_state!(other) do
    raise ArgumentError,
          "npc state must be :disabled, :hidden or :cloaked, got: #{inspect(other)}"
  end

  @spec validate_trigger!(term()) :: Placement.trigger() | nil
  defp validate_trigger!(nil), do: nil

  defp validate_trigger!({xs, ys})
       when is_integer(xs) and xs >= 0 and is_integer(ys) and ys >= 0 do
    {xs, ys}
  end

  defp validate_trigger!(other) do
    raise ArgumentError,
          "npc trigger must be a {non_neg_integer, non_neg_integer} tuple, got: #{inspect(other)}"
  end

  @spec derive_npc_id(module()) :: npc_id()
  # Compile-time: the NPC id is derived from the NPC module's own name.
  # sobelow_skip ["DOS.StringToAtom"]
  defp derive_npc_id(mod) do
    mod
    |> Macro.underscore()
    |> String.replace("/", "_")
    |> String.to_atom()
  end

  @spec derive_events!(module(), Path.t()) :: [String.t()]
  defp derive_events!(mod, file) do
    case Module.get_definition(mod, {:on_event, 2}) do
      nil ->
        []

      {:v1, _kind, _meta, clauses} ->
        clauses
        |> Enum.sort_by(fn {meta, _args, _guards, _body} -> meta[:line] end)
        |> Enum.map(&extract_event_label!(&1, mod, file))
        |> Enum.uniq()
    end
  end

  @spec extract_event_label!(tuple(), module(), Path.t()) :: String.t()
  defp extract_event_label!({_meta, [label | _rest], _guards, _body}, _mod, _file)
       when is_binary(label) do
    label
  end

  defp extract_event_label!({meta, _args, _guards, _body}, mod, file) do
    raise CompileError,
      file: file,
      line: meta[:line],
      description: "#{inspect(mod)}.on_event/2 clause heads must be literal strings"
  end
end
