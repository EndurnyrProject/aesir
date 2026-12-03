defmodule Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.Codegen do
  @moduledoc """
  Final stage of the rAthena item-script transpiler: NPC-transpiler AST ->
  Aesir `on_use` DSL source string.

  Walks the statement list produced by `Aesir.ZoneServer.Npc.Transpiler.Parser`
  (the shared rAthena front end), consulting `CommandSet` (supported
  commands/reads) and `Resolver` (rAthena constants -> Aesir values), and emits
  a single Elixir expression that `ScriptCompiler` compiles unchanged. The emit
  is all-or-nothing: the moment any command, read, or construct falls outside
  the supported subset it returns `{:error, {:unsupported, detail}}` and
  produces no source.

  ## ctx threading

  Every emitted DSL op takes `ctx` first and returns `ctx`. The body is one
  expression that evaluates to the threaded `ctx`:

  - a single statement is the bare call, e.g. `heal(ctx, hp: 45)`;
  - a single `if` is the bare `if/else` expression, each branch returning `ctx`;
  - multiple statements rebind `ctx` line by line and return it:

        ctx = heal(ctx, hp: 45)
        ctx = sc_start(ctx, :sc_blessing, 60000, 10)
        ctx

  An empty `else` branch emits `ctx`, so `if` returns `ctx` either way.

  ## `rand`

  rAthena `rand(a, b)` is inclusive `a..b` and `rand(n)` is `0..n-1`. In a `heal`
  amount it becomes a range literal (`heal` rolls within it); anywhere else it
  becomes `Enum.random/1`. No randomness happens at transpile time — same script,
  same string.

  ## `warp`

  `warp "map",x,y` emits `warp(ctx, "map", x, y)`. The two string-target forms
  `warp "Random",0,0` (fly wing) and `warp "SavePoint",0,0` (butterfly wing) emit
  the one-arg DSL atom form `warp(ctx, :random)` / `warp(ctx, :save_point)` via
  `CommandSet.warp_target/1`.

  ## `sc_start`

  The base `sc_start type,ticks,val1` form emits `sc_start(ctx, status, ticks,
  val1)` via the standard `CommandSet` rule. rAthena's optional `rate` (out of
  10000) and `flag` arguments — `sc_start type,ticks,val1,rate{,flag}`, common on
  foods that carry a chance to inflict a negative status — are passed through:
  `sc_start(ctx, status, ticks, val1, rate)` and, with a flag,
  `sc_start(ctx, status, ticks, val1, rate, flag)`, so the status defense makes
  the one roll. A `rate` of `10000` with no flag collapses back to the plain
  call. The six-arg GID-targeted form is unsupported.

  `sc_start4 type,ticks,val1,val2,val3,val4` uses the same DSL operation with
  a four-value list. Optional rate and flag arguments have the same semantics
  as `sc_start`; explicit unit targets remain unsupported.

  `sc_start2` is supported for the research, max HP/SP, Life Potion, Vitata 500
  and Akaraje statuses, filling the unused last two values with zero. Other two-value
  statuses remain rejected until their complete parameter semantics are implemented.
  Elemental Change also accepts an element constant in its second value.
  Temporary card scripts accept a card ID and a validated `EFST_*` icon (or
  numeric icon ID), using the same four-value DSL and optional rate/flag tail.

  ## Script-local assignments

  Integer `.@var` assignments use the context's script-local store. Reads default
  to zero, assignments evaluate once in statement order, and branch updates
  remain visible to later statements.

  ## Zeny assignments and exits

  `Zeny = expr` and its compound-assignment forms use the balance parameter
  setter, not a character variable or a credit operation. The setter performs
  signed 32-bit conversion and ends the script if the result is negative.
  A plain `end;` also terminates execution while preserving prior effects.

  ## Char variable increments

  `Var++;` / `Var--;` on a bare permanent char variable (e.g. `RouletteGold++`,
  the Roulette-coin currency) arrive desugared by the parser as the
  self-referencing assignment `{:assign, {:name, v}, {:bin, op, {:name, v},
  {:int, 1}}}` and emit a `set_char_var`/`get_char_var` round-trip,
  `set_char_var(ctx, :Var, get_char_var(ctx, :Var, 0) + 1)`, using the verbatim
  rAthena name as the atom key — matching the NPC transpiler's char-var
  convention.

  ## `monster`

  `monster "map",x,y,"name",mob,amount{,"event"}` emits `summon_mob/2`. `"this"`
  is the player's map (no `:map`), the display name is dropped, `-1-MOBG_*`
  folds to the group's negative monster id, a negative literal coordinate is
  `at: :near` (next to the player) and a zero one `at: :random`, as in
  `mob_once_spawn_sub`. The size/ai tail is unsupported.

  ## Announce flags

  A `bc_*` broadcast-flag argument may be a single constant, an integer literal
  (decimal or hex), or a `|` union (`bc_all|bc_blue`); unions are folded to
  their integer value at transpile time via `Flags`.
  """

  alias Aesir.ZoneServer.Announcement.Flags
  alias Aesir.ZoneServer.Mmo.Element
  alias Aesir.ZoneServer.Mmo.ItemManagement.ItemDialogs
  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.CommandSet
  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.Resolver
  alias Aesir.ZoneServer.Mmo.MobManagement.SummonGroups
  alias Aesir.ZoneServer.Mmo.Option
  alias Aesir.ZoneServer.Npc.Transpiler.Resolver, as: NpcResolver

  @type ast_stmt :: tuple()
  @type detail :: term()

  @binary_ops [:+, :-, :*, :/, :>, :<, :>=, :<=, :==, :!=]
  @logic_ops [:&&, :||]
  @comparison_ops [:>, :<, :>=, :<=, :==, :!=]
  @option_names %{"Option_Wug" => :wug, "Option_Wugrider" => :wugrider}

  @spec generate([ast_stmt()]) :: {:ok, String.t()} | {:error, {:unsupported, detail()}}
  def generate(stmts) when is_list(stmts) do
    case Enum.flat_map(stmts, &unblock/1) do
      [{:cmd, "callfunc", [{:str, name} | args]}] -> render_item_dialog(name, args)
      _ordinary -> render_stmts(stmts)
    end
  end

  defp render_item_dialog(name, args) do
    with {:ok, values} <-
           map_ok(args, fn
             {:int, value} -> {:ok, value}
             other -> unsupported({:expression, other})
           end),
         {:ok, {helper, values}} <- ItemDialogs.resolve(name, values) do
      {:ok, "ItemDialogs.stage(ctx, #{inspect(helper)}, #{inspect(values)})"}
    else
      :error -> unsupported("callfunc")
      {:error, _reason} = error -> error
    end
  end

  @spec render_stmts([ast_stmt()]) :: {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp render_stmts(stmts) do
    case Enum.flat_map(stmts, &unblock/1) do
      [] -> {:ok, "ctx"}
      [stmt] -> render_stmt(stmt)
      flat -> render_block(flat)
    end
  end

  defp render_block(stmts) do
    with {:ok, exprs} <- map_ok(stmts, &render_stmt/1) do
      body = exprs |> Enum.map(&"ctx = #{&1}") |> Kernel.++(["ctx"]) |> Enum.join("\n")
      {:ok, body}
    end
  end

  @spec unblock(ast_stmt()) :: [ast_stmt()]
  defp unblock({:block, stmts}), do: Enum.flat_map(stmts, &unblock/1)
  defp unblock(stmt), do: [stmt]

  @spec render_stmt(ast_stmt()) :: {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp render_stmt({:cmd, name, args}), do: render_command(name, args)

  defp render_stmt({:assign, {:var, :local, name, :int}, expr}) do
    with {:ok, value} <- render_expr(expr),
         do: {:ok, "set_local(ctx, #{inspect(String.to_atom(name))}, #{value})"}
  end

  defp render_stmt({:assign, {:name, "Zeny"}, expr}) do
    with {:ok, value} <- render_expr(expr), do: {:ok, "set_zeny(ctx, #{value})"}
  end

  defp render_stmt({:assign, {:name, name}, {:bin, op, {:name, name}, {:int, 1}}})
       when op in [:+, :-] do
    key = inspect(String.to_atom(name))
    {:ok, "set_char_var(ctx, #{key}, get_char_var(ctx, #{key}, 0) #{op} 1)"}
  end

  defp render_stmt({:if, cond_expr, then_stmts, else_stmts}) do
    with {:ok, cond_src} <- render_condition(cond_expr),
         {:ok, then_src} <- render_stmts(then_stmts),
         {:ok, else_src} <- render_stmts(else_stmts) do
      {:ok, "if #{cond_src} do\n#{indent(then_src)}\nelse\n#{indent(else_src)}\nend"}
    end
  end

  defp render_stmt(other), do: unsupported({:statement, other})

  @spec render_command(String.t(), [term()]) ::
          {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp render_command("end", []), do: {:ok, "throw({:script_end, ctx})"}

  defp render_command("warp", [{:str, target}, _x, _y] = args) do
    case CommandSet.warp_target(target) do
      {:ok, dsl_atom} -> {:ok, "warp(ctx, #{dsl_atom})"}
      :error -> render_known_command("warp", args)
    end
  end

  defp render_command("sc_start", [status, ticks, val1, rate | flag])
       when flag == [] or (is_list(flag) and length(flag) == 1) do
    with {:ok, s} <- render_arg(:status, status),
         {:ok, t} <- render_arg(:int, ticks),
         {:ok, v} <- render_arg(:int, val1),
         {:ok, r} <- render_arg(:int, rate),
         {:ok, f} <- render_flag(flag) do
      render_sc_start_rate(s, t, v, r, f)
    end
  end

  defp render_command("sc_start2", [
         {:name, "SC_ITEMSCRIPT"} = status,
         ticks,
         card,
         {:name, icon} | opts
       ])
       when length(opts) <= 2 do
    case Resolver.resolve_status_icon(icon) do
      {:ok, id} ->
        render_command("sc_start4", [status, ticks, card, {:int, id}, {:int, 0}, {:int, 0} | opts])

      {:error, reason} ->
        unsupported(reason)
    end
  end

  defp render_command("sc_start2", [{:name, name} = status, ticks, val1, val2 | opts])
       when name in [
              "SC_ITEMSCRIPT",
              "SC_PROMOTE_HEALTH_RESERCH",
              "SC_ENERGY_DRINK_RESERCH",
              "SC_INCREASE_MAXHP",
              "SC_INCREASE_MAXSP",
              "SC_ACARAJE",
              "SC_S_LIFEPOTION",
              "SC_L_LIFEPOTION",
              "SC_VITATA_500"
            ] and length(opts) <= 2 do
    render_command("sc_start4", [status, ticks, val1, val2, {:int, 0}, {:int, 0} | opts])
  end

  defp render_command("sc_start4", [
         {:name, "SC_ELEMENTALCHANGE"} = status,
         ticks,
         val1,
         {:name, element},
         val3,
         val4 | opts
       ])
       when length(opts) <= 2 do
    case Resolver.resolve_element(element) do
      {:ok, element} ->
        render_command("sc_start4", [
          status,
          ticks,
          val1,
          {:int, Element.id(element)},
          val3,
          val4 | opts
        ])

      {:error, reason} ->
        unsupported(reason)
    end
  end

  defp render_command("sc_start4", [status, ticks, val1, val2, val3, val4 | opts])
       when length(opts) <= 2 do
    rate = Enum.at(opts, 0, {:int, 10_000})

    with {:ok, s} <- render_arg(:status, status),
         {:ok, t} <- render_arg(:int, ticks),
         {:ok, values} <- map_ok([val1, val2, val3, val4], &render_arg(:int, &1)),
         {:ok, r} <- render_arg(:int, rate),
         {:ok, f} <- render_flag(Enum.drop(opts, 1)) do
      render_sc_start_rate(s, t, "[#{Enum.join(values, ", ")}]", r, f)
    end
  end

  defp render_command("monster", [map, x, y, _display, mob, amount | event])
       when length(event) <= 1 do
    with {:ok, mob} <- monster_mob(mob),
         {:ok, map} <- monster_map(map),
         {:ok, at} <- monster_at(x, y),
         {:ok, amount} <- monster_amount(amount),
         {:ok, event} <- monster_event(event) do
      opts = Enum.reject([mob, map, at, amount, event], &is_nil/1)
      {:ok, "summon_mob(ctx, #{Enum.join(opts, ", ")})"}
    end
  end

  defp render_command(name, args), do: render_known_command(name, args)

  defp monster_mob({:bin, :-, {:neg, {:int, 1}}, {:name, group}}) do
    case SummonGroups.type(group) do
      {:ok, type} -> {:ok, "mob_id: #{-1 - type}"}
      :error -> unsupported({:unknown_const, group})
    end
  end

  defp monster_mob({:int, id}), do: {:ok, "mob_id: #{id}"}
  defp monster_mob({:str, aegis}), do: {:ok, "mob_name: #{inspect(aegis)}"}

  defp monster_mob(expr) do
    with {:ok, source} <- render_expr(expr), do: {:ok, "mob_id: #{source}"}
  end

  defp monster_map({:str, "this"}), do: {:ok, nil}
  defp monster_map({:str, map}), do: {:ok, "map: #{inspect(map)}"}
  defp monster_map(other), do: unsupported({:expected_string, other})

  # The reference places a negative coordinate next to the attached player, then
  # any coordinate still off the map on a random cell (`mob_once_spawn_sub`).
  defp monster_at(x, y) do
    with {:ok, x} <- literal_int(x), {:ok, y} <- literal_int(y) do
      cond do
        x < 0 or y < 0 -> {:ok, "at: :near"}
        x == 0 or y == 0 -> {:ok, "at: :random"}
        true -> {:ok, "at: {#{x}, #{y}}"}
      end
    end
  end

  defp monster_amount({:int, 1}), do: {:ok, nil}

  defp monster_amount(expr) do
    with {:ok, source} <- render_expr(expr), do: {:ok, "amount: #{source}"}
  end

  defp monster_event([]), do: {:ok, nil}
  defp monster_event([{:str, ""}]), do: {:ok, nil}
  defp monster_event([{:str, event}]), do: {:ok, "event: #{inspect(event)}"}
  defp monster_event([other]), do: unsupported({:expected_string, other})

  defp literal_int({:int, n}), do: {:ok, n}
  defp literal_int({:neg, {:int, n}}), do: {:ok, -n}
  defp literal_int(other), do: unsupported({:expected_literal_int, other})

  defp render_flag([]), do: {:ok, nil}
  defp render_flag([flag]), do: render_arg(:int, flag)

  @spec render_sc_start_rate(String.t(), String.t(), String.t(), String.t(), String.t() | nil) ::
          {:ok, String.t()}
  defp render_sc_start_rate(status, ticks, val, "10000", nil),
    do: {:ok, "sc_start(ctx, #{status}, #{ticks}, #{val})"}

  defp render_sc_start_rate(status, ticks, val, rate, nil),
    do: {:ok, "sc_start(ctx, #{status}, #{ticks}, #{val}, #{rate})"}

  defp render_sc_start_rate(status, ticks, val, rate, flag),
    do: {:ok, "sc_start(ctx, #{status}, #{ticks}, #{val}, #{rate}, #{flag})"}

  @spec render_known_command(String.t(), [term()]) ::
          {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp render_known_command(name, args) do
    case CommandSet.command(name) do
      {:ok, rule} -> render_rule(rule, args)
      :error -> unsupported(name)
    end
  end

  defp render_rule(%{shape: :heal, dsl: dsl}, [hp_expr, sp_expr]) do
    with {:ok, hp_opt} <- heal_opt("hp", hp_expr),
         {:ok, sp_opt} <- heal_opt("sp", sp_expr) do
      case Enum.reject([hp_opt, sp_opt], &is_nil/1) do
        [] -> {:ok, "#{dsl}(ctx)"}
        opts -> {:ok, "#{dsl}(ctx, #{Enum.join(opts, ", ")})"}
      end
    end
  end

  defp render_rule(%{shape: :itemskill, dsl: dsl}, [skill_expr, level_expr, flag_expr]) do
    with {:ok, skill} <- render_arg(:skill, skill_expr),
         {:ok, level} <- render_arg(:int, level_expr),
         {:ok, flag} <- itemskill_requirement(flag_expr) do
      {:ok, "#{dsl}(ctx, #{skill}, level: #{level}, keep_requirement: #{flag})"}
    end
  end

  defp render_rule(%{shape: :itemskill, dsl: dsl}, [skill_expr, level_expr]) do
    with {:ok, skill} <- render_arg(:skill, skill_expr),
         {:ok, level} <- render_arg(:int, level_expr) do
      {:ok, "#{dsl}(ctx, #{skill}, level: #{level})"}
    end
  end

  defp render_rule(%{shape: :call, dsl: dsl, args: types}, args)
       when length(types) == length(args),
       do: render_call(dsl, types, args)

  defp render_rule(%{shape: :call, dsl: dsl, args: types, min_args: min}, args)
       when length(args) >= min and length(args) < length(types),
       do: render_call(dsl, Enum.take(types, length(args)), args)

  defp render_rule(%{shape: :item_group_optional, dsl: dsl, args: types}, args) do
    with {:ok, rendered} <- render_item_group_optional(args, types) do
      {:ok, "#{dsl}(ctx, #{Enum.join(rendered, ", ")})"}
    end
  end

  defp render_rule(%{shape: :announce, dsl: dsl, fixed: fixed}, args)
       when length(args) >= fixed do
    kept = Enum.take(args, fixed + 1)

    with {:ok, rendered} <-
           map_ok(Enum.with_index(kept), fn {arg, i} -> render_announce_arg(arg, i, fixed) end) do
      {:ok, "#{dsl}(ctx, #{Enum.join(rendered, ", ")})"}
    end
  end

  # unitskilluseid <unit_id>,"<skill>",<level>{, ...}: the cast must be the
  # running script's own player, so the unit id is only accepted as
  # getcharid(3) (the player's block id). The optional target/casttime/cancel/
  # msg/ignore-range tail has no DSL equivalent and no shipped item uses it.
  defp render_rule(%{shape: :unit_skill_use, dsl: dsl}, [unit_expr, skill_expr, level_expr]) do
    with :ok <- render_unit_self(unit_expr),
         {:ok, skill} <- render_arg(:skill, skill_expr),
         {:ok, level} <- render_arg(:int, level_expr) do
      {:ok, "#{dsl}(ctx, #{skill}, level: #{level})"}
    end
  end

  defp render_rule(rule, args), do: unsupported({:arity, rule.dsl, args})

  defp render_call(dsl, types, args) do
    with {:ok, rendered} <- map_ok(Enum.zip(types, args), fn {t, a} -> render_arg(t, a) end) do
      case rendered do
        [] -> {:ok, "#{dsl}(ctx)"}
        _args -> {:ok, "#{dsl}(ctx, #{Enum.join(rendered, ", ")})"}
      end
    end
  end

  defp render_unit_self({:call, "getcharid", [{:int, 3}]}), do: :ok
  defp render_unit_self(other), do: unsupported({:unit_skill_use_target, other})

  defp render_item_group_optional(args, types) when length(args) == length(types) do
    types
    |> render_args(args)
    |> append_default_subgroup()
  end

  defp render_item_group_optional(args, types) when length(args) == length(types) + 1,
    do: render_args(types ++ [:int], args)

  defp render_item_group_optional(args, _types),
    do: unsupported({:arity, :item_group_optional, args})

  defp render_args(types, args),
    do: map_ok(Enum.zip(types, args), fn {type, arg} -> render_arg(type, arg) end)

  defp append_default_subgroup({:ok, rendered}), do: {:ok, rendered ++ ["0"]}
  defp append_default_subgroup(error), do: error

  @spec render_announce_arg(term(), non_neg_integer(), pos_integer()) ::
          {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp render_announce_arg(arg, i, fixed) when i == fixed - 1, do: render_arg(:flag, arg)
  defp render_announce_arg(arg, _i, _fixed), do: render_expr(arg)

  @spec heal_opt(String.t(), term()) ::
          {:ok, String.t() | nil} | {:error, {:unsupported, detail()}}
  defp heal_opt(_label, {:int, 0}), do: {:ok, nil}
  defp heal_opt(label, {:int, n}), do: {:ok, "#{label}: #{n}"}
  defp heal_opt(label, {:neg, {:int, n}}), do: {:ok, "#{label}: #{-n}"}

  defp heal_opt(label, {:call, "rand", [{:int, a}, {:int, b}]}),
    do: {:ok, "#{label}: #{a}..#{b}"}

  defp heal_opt(label, {:call, "rand", [{:int, n}]}),
    do: {:ok, "#{label}: 0..#{n - 1}"}

  defp heal_opt(_label, other), do: unsupported({:heal_amount, other})

  @spec render_arg(atom(), term()) :: {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp render_arg(:expr, expr), do: render_expr(expr)

  defp render_arg(:option, {:name, name}) do
    case Map.fetch(@option_names, name) do
      {:ok, option} -> {:ok, Integer.to_string(Option.id(option))}
      :error -> unsupported({:unknown_const, name})
    end
  end

  defp render_arg(:int, {:int, n}), do: {:ok, Integer.to_string(n)}
  defp render_arg(:int, {:neg, {:int, n}}), do: {:ok, Integer.to_string(-n)}
  defp render_arg(:int, other), do: unsupported({:expected_literal_int, other})

  defp render_arg(:flag, expr) do
    with {:ok, value} <- flag_value(expr), do: {:ok, Integer.to_string(value)}
  end

  defp render_arg(:string, {:str, s}), do: {:ok, inspect(s)}
  defp render_arg(:string, other), do: unsupported({:expected_string, other})

  defp render_arg(:status, {:name, name}),
    do: resolved(Resolver.resolve_status(name), &inspect/1)

  defp render_arg(:effect, {:name, name}),
    do: resolved(Resolver.resolve_effect(name), &inspect/1)

  defp render_arg(:item, {:name, name}),
    do: resolved(Resolver.resolve_item(name), &Integer.to_string/1)

  defp render_arg(:item, {:int, id}),
    do: resolved(Resolver.resolve_item(id), &Integer.to_string/1)

  defp render_arg(:item, expr), do: render_expr(expr)

  defp render_arg(:item_group, {:name, name}),
    do: resolved(Resolver.resolve_item_group(name), &inspect/1)

  defp render_arg(:skill, {:name, name}),
    do: resolved(Resolver.resolve_skill(name), &Integer.to_string/1)

  # A skill argument is written as a quoted name just as often as a bare
  # constant ("ITEM_ENCHANTARMS"); both resolve against the same catalog.
  defp render_arg(:skill, {:str, name}),
    do: resolved(Resolver.resolve_skill(name), &Integer.to_string/1)

  defp render_arg(:skill, {:int, id}),
    do: resolved(Resolver.resolve_skill(id), &Integer.to_string/1)

  defp render_arg(type, other), do: unsupported({type, other})

  defp itemskill_requirement({:name, value}) when value in ["true", "false"],
    do: {:ok, value}

  defp itemskill_requirement({:int, value}),
    do: {:ok, if(value != 0, do: "true", else: "false")}

  defp itemskill_requirement({:neg, {:int, value}}), do: itemskill_requirement({:int, -value})

  defp itemskill_requirement(other), do: unsupported({:invalid_itemskill_requirement, other})

  @spec flag_value(term()) :: {:ok, integer()} | {:error, {:unsupported, detail()}}
  defp flag_value({:int, n}), do: {:ok, n}

  defp flag_value({:name, name} = expr) do
    if String.starts_with?(String.downcase(name), "bc_") do
      case Flags.value(name) do
        {:ok, value} -> {:ok, value}
        :error -> unsupported({:unknown_const, name})
      end
    else
      unsupported({:expected_flag, expr})
    end
  end

  defp flag_value({:bin, :|, lhs, rhs}) do
    with {:ok, l} <- flag_value(lhs),
         {:ok, r} <- flag_value(rhs) do
      {:ok, Bitwise.bor(l, r)}
    end
  end

  defp flag_value(other), do: unsupported({:expected_flag, other})

  defp render_condition({:bin, op, _, _} = expr) when op in @comparison_ops,
    do: render_expr(expr)

  defp render_condition({:bin, op, lhs, rhs}) when op in @logic_ops do
    with {:ok, l} <- render_condition(lhs), {:ok, r} <- render_condition(rhs) do
      operator = if op == :&&, do: "and", else: "or"
      {:ok, "(#{l} #{operator} #{r})"}
    end
  end

  defp render_condition({:not, expr}) do
    with {:ok, source} <- render_condition(expr), do: {:ok, "not (#{source})"}
  end

  defp render_condition(expr) do
    with {:ok, source} <- render_expr(expr), do: {:ok, "Rathena.truthy?(#{source})"}
  end

  @spec render_expr(term()) :: {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp render_expr({:int, n}), do: {:ok, Integer.to_string(n)}
  defp render_expr({:str, s}), do: {:ok, inspect(s)}
  defp render_expr({:neg, {:int, n}}), do: {:ok, Integer.to_string(-n)}

  defp render_expr({:neg, expr}) do
    with {:ok, src} <- render_expr(expr), do: {:ok, "(0 - #{src})"}
  end

  defp render_expr({:not, _} = expr) do
    with {:ok, condition} <- render_condition(expr), do: {:ok, "Rathena.bool_int(#{condition})"}
  end

  defp render_expr({:var, :local, name, :int}),
    do: {:ok, "get_local(ctx, #{inspect(String.to_atom(name))}, 0)"}

  defp render_expr({:name, name}) do
    case CommandSet.read(name) do
      {:ok, dsl} -> {:ok, "#{dsl}(ctx)"}
      :error -> render_const(name)
    end
  end

  defp render_expr({:call, "rand", [a, b]}) do
    with {:ok, lo} <- render_expr(a), {:ok, hi} <- render_expr(b) do
      {:ok, "Enum.random(#{lo}..#{hi})"}
    end
  end

  defp render_expr({:call, "rand", [n]}) do
    with {:ok, src} <- render_expr(n), do: {:ok, "Enum.random(0..(#{src} - 1))"}
  end

  defp render_expr({:call, "countitem", [id]}),
    do: resolved(resolve_item_expr(id), &"count_item(ctx, #{&1})")

  defp render_expr({:call, name, args}) do
    case CommandSet.call_read(name) do
      {:ok, %{shape: :item_group_optional, dsl: dsl, args: types}} ->
        with {:ok, rendered} <- render_item_group_optional(args, types) do
          {:ok, "#{dsl}(ctx, #{Enum.join(rendered, ", ")})"}
        end

      {:ok, %{shape: :call} = rule} ->
        render_rule(rule, args)

      :error ->
        unsupported({:unknown_call, name})
    end
  end

  defp render_expr({:bin, op, lhs, rhs}) when op in @binary_ops do
    with {:ok, l} <- render_expr(lhs), {:ok, r} <- render_expr(rhs), do: {:ok, binop(op, l, r)}
  end

  defp render_expr({:bin, op, _, _} = expr) when op in @logic_ops do
    with {:ok, condition} <- render_condition(expr), do: {:ok, "Rathena.bool_int(#{condition})"}
  end

  defp render_expr(other), do: unsupported({:expression, other})

  @spec render_const(String.t()) :: {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp render_const("SC_" <> _ = name), do: npc_constant(name)
  defp render_const("Ele_" <> _ = name), do: resolved(Resolver.resolve_element(name), &inspect/1)
  defp render_const("Job_" <> _ = name), do: resolved(Resolver.resolve_class(name), &inspect/1)

  defp render_const("bc_" <> _ = name) do
    with {:ok, value} <- flag_value({:name, name}), do: {:ok, Integer.to_string(value)}
  end

  defp render_const("ITEMINFO_VIEW"), do: {:ok, "11"}

  defp render_const("EQI_" <> _ = name) do
    case NpcResolver.equip_slot(name) do
      {:ok, index} -> {:ok, Integer.to_string(index)}
      :error -> unsupported({:unknown_const, name})
    end
  end

  defp render_const("W_" <> _ = name), do: npc_constant(name)

  defp render_const(name), do: unsupported({:unknown_const, name})

  defp npc_constant(name) do
    case NpcResolver.constant(name) do
      {:ok, source} -> {:ok, source}
      :error -> unsupported({:unknown_const, name})
    end
  end

  defp resolve_item_expr({:int, id}), do: Resolver.resolve_item(id)
  defp resolve_item_expr({:name, name}), do: Resolver.resolve_item(name)
  defp resolve_item_expr(other), do: {:error, {:unknown_symbol, inspect(other)}}

  @spec binop(atom(), String.t(), String.t()) :: String.t()
  defp binop(:/, l, r), do: "div(#{l}, #{r})"
  defp binop(op, l, r), do: "(#{l} #{op} #{r})"

  @spec resolved(
          {:ok, term()} | {:error, {:unknown_symbol, String.t()}},
          (term() -> String.t())
        ) :: {:ok, String.t()} | {:error, {:unsupported, detail()}}
  defp resolved({:ok, value}, render), do: {:ok, render.(value)}

  defp resolved({:error, {:unknown_symbol, sym}}, _render),
    do: unsupported({:unknown_symbol, sym})

  @spec map_ok([term()], (term() -> {:ok, term()} | {:error, term()})) ::
          {:ok, [term()]} | {:error, term()}
  defp map_ok(items, fun) do
    Enum.reduce_while(items, {:ok, []}, fn item, {:ok, acc} ->
      case fun.(item) do
        {:ok, value} -> {:cont, {:ok, [value | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, acc} -> {:ok, Enum.reverse(acc)}
      error -> error
    end
  end

  @spec indent(String.t()) :: String.t()
  defp indent(source) do
    source
    |> String.split("\n")
    |> Enum.map_join("\n", &"  #{&1}")
  end

  @spec unsupported(detail()) :: {:error, {:unsupported, detail()}}
  defp unsupported(detail), do: {:error, {:unsupported, detail}}
end
