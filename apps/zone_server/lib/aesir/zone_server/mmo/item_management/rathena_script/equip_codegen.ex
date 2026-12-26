defmodule Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.EquipCodegen do
  @moduledoc """
  Final stage of the equip-script transpiler: NPC-transpiler AST -> input-pure
  `EquipScript.program()` term.

  Walks the statement list produced by `Aesir.ZoneServer.Npc.Transpiler.Parser`
  (the shared rAthena front end) for an equip item's `Script`, consulting
  `BonusKeys` for supported destinations, and emits a plain-data bonus program.
  The emit is all-or-nothing (spec goal 5): the first out-of-vocabulary construct
  aborts the whole item with `{:error, {:unsupported, detail}}` and produces no
  program — the runtime never sees a partial one.

  ## Refine-variable inlining

  The `.@r = getrefine();` idiom is handled at transpile time. An assignment to
  a `.@`-scoped variable binds its name to a compiled, input-pure expression in
  a transpile-time environment; every later `.@r` use is substituted, so the
  emitted program is pure in the `EquipScript.inputs()` (refine, base level, job
  level) and the evaluator needs no variable environment. Later assignments
  shadow earlier ones. Compound assignment (`.@x += n`) is desugared by the
  front end to `.@x = .@x + n`, so it needs no special handling.

  Assignments inside an `if` branch are supported by folding the two branch
  environments back together at the join: a variable an `if` may have reassigned
  takes the branch-selecting ternary `cond ? then_value : else_value` at every
  later use, keeping the value input-pure even though it depended on the branch
  taken (`merge_envs/4`). A side that leaves the variable untouched reads the
  pre-`if` value, or `0` when the variable did not exist yet (rAthena's unset
  `.@var`). Bonuses emitted *inside* a branch already see that branch's evolving
  environment, so they inline the branch-local value directly.

  ## Vocabulary

  - `{:assign, {:var, :local, name, :int}, ast}` — inline-bind, emit nothing;
    inside an `if` branch it feeds `merge_envs/4` (see Refine-variable inlining).
  - `bonus bKey,amount` — `{:bonus, destination, expr}` when `bKey` resolves via
    `BonusKeys` (miss -> `{:unknown_bonus_key, key}`); any other command name and
    any other `bonus` shape is unsupported. Destinations carrying a
    `BonusKeys.destination_scale/1` factor emit the amount **expression**
    multiplied by it, so a refine-dependent amount converts units too.
  - `bonus bKey` (no argument) — rAthena's boolean-flag idiom
    (`bonus bUnbreakableWeapon;`): compiles exactly like `bonus bKey,1`.
  - `bonus bKey,CONST` — `{:set, destination, const}` for the constant-valued
    keys in `BonusKeys.value_schema/1` (`bAtkEle`, `bDefEle`), whose argument is
    an element constant rather than an amount. An unresolvable constant is
    `{:unresolved_param, detail}`.
  - `bonus bKey,PARAM` — `{:bonus, {family, param}, amount}` for the
    single-argument param-constant keys in `BonusKeys.flag_param_schema/1`
    (`bIgnoreDefRace,RC_Brute`), whose lone argument is a race/class constant and
    whose amount is the schema's fixed value (rAthena's full-effect 100). The
    param resolves exactly like a `bonus2` key.
  - `bonus2 bKey,param,amount` — `{:bonus, {family, param}, expr}` when `bKey`
    resolves via `BonusKeys.param_schema/1` and `param` resolves through
    `Resolver` according to the schema's param kind (race/element/size/class/status/race2
    via a `{:name, const}` constant, race/race2/element/size also via an `{:int, id}` literal,
    skill via a `{:name, const}` bare name, a
    `{:str, name}` quoted name — the corpus idiom `bonus2 bSkillAtk,"SM_BASH",n`
    — or an `{:int, id}` literal, and item via a bare `{:int, id}` kept verbatim).
    A key in `BonusKeys.pair_schema/1` instead takes two
    amounts and expands to TWO `{:bonus, dest, expr}` instructions, one per
    destination, each summing independently. A key in
    `BonusKeys.interval_family/1` (`bHPRegenRate`/`bHPLossRate`) instead carries
    an amount and a positive-integer interval; the interval becomes the
    destination param, emitting `{:bonus, {family, interval}, expr}` so
    equal-interval contributions sum. `RC_Boss` is a sentinel: on an `:addrace`/`:subrace`
    family it redirects to `:addclass`/`:subclass`; on any other family it is
    unsupported. A non-constant or unresolvable param is
    `{:unresolved_param, detail}`; any other shape is unsupported.
  - `bonus3 bKey,param,amount,flag` — the sub-resist and on-hit status families
    retain the normalized trigger flag in `{family, {param, flag}}`.
  - `bonus3 bAddMonsterDropItem,iid,r,n` and `bAddMonsterIdDropItem` emit a
    three-element destination gated by race or monster id.
  - `bonus3`/`bonus4`/`bonus5` autocast shapes emit `:auto_cast` instructions;
    `bonus3`/`bonus4` on-skill status shapes emit their keyed status bonuses.
  - `bonus4 bAddEff` / `bAddEffWhenHit` emits the ordinary flagged chance plus
    a sibling duration-family entry carrying the millisecond override.
  - `bonus2`/`bonus3` HP/SP vanish shapes emit sibling chance/percent families
    keyed by a normalized battle flag or target race.
  - `skill <skill id>,<level>{,<flag>}` — `{:grant_skill, id, expr}`, granting the
    wearer a castable skill at `level` while the item is worn. The skill id
    resolves like a `bonus2` skill param (constant name, quoted name, or literal
    id); the level is an ordinary amount expression; the optional trigger flag is
    dropped, since an equip grant is always the worn-item temporary skill.
  - `if (cond) then [else]` — `{:if, cond, then, else}` when `cond` is an
    input-pure boolean over comparisons / `&&` / `||`, an `isequipped(...)`
    multiset check (optionally negated with `!`), or a job comparison:
    `Class`/`BaseClass`/`BaseJob` `==`/`!=` a `Job_*` constant compiles to
    `{:job_cmp, op, reader, job}`, resolved through `JobLineage` at runtime. A
    read outside this vocabulary is unsupported.
  - `hateffect <HAT_EF_*>,<flag>` — `{:hat_effect, id, enabled?}`, turning a
    persistent unit effect on or off; the flag is `true` or `false`.
  - Equipment reads use the wearer's slot snapshot: `getequipid(slot)`,
    `getequiprefinerycnt(slot)`, and `getiteminfo(getequipid(slot), ITEMINFO_VIEW)`.
    Empty slots retain the script command's `-1` id/view and `0` refine defaults.
  - Numeric expressions in conditions use zero/nonzero truthiness.
  - Expressions are input-pure only: integer literals (including negated),
    `getrefine()` -> `:refine`, `eaclass()` -> `:job_mapid` (the wearer's job
    bitfield), the `&` mask -> `:band`, `BaseLevel` -> `:base_level`, `JobLevel` ->
    `:job_level`, `Hp` -> `:current_hp`, `getmapflag(<map>,<mf_*>)` -> `{:map_flag, map, flag}`
    for the PvP flags, inlined `.@var`, `+ - * /` arithmetic (`/` -> `:div`, matching
    C/Elixir truncating integer division), and the `cond ? a : b` ternary ->
    `{:ternary, cond, a, b}`, `getskilllv(<skill>)` -> `{:skill_lv, id}`
    (the wearer's learned level of a skill, resolved like a `bonus2` skill
    param), `readparam(<stat>)` -> `{:stat, atom}` (the wearer's base stat,
    for the base/trait stat constants only), `getrandomoptinfo(<ROA_*>)` ->
    `{:random_option, field}` (the running random option's id, value or param),
    `getpetinfo(<PETINFO_*>)` -> `{:pet_info, field}` (the owner's pet; the
    string `PETINFO_NAME` is supported in string comparisons), `PET_INTIMATE_*` thresholds,
    and the pure two-argument integer
    combinators `min(a,b)`, `max(a,b)` and `pow(base,exp)` over the same
    input-pure operands, and a bare comparison used as an integer
    (`2+3*(getrefine()>5)`) -> `{:bool, cond}` (1/0). `rand(...)` and every other
    call are unsupported.

  - `petautobonus`/`petautobonus2`/`petautobonus3` — `{:pet_autobonus, spec,
    rate, duration}` with the argument shapes of `autobonus*`. The battle flag
    is normalised for pet auto-bonuses with `BattleFlags.fill_battle/1`; an
    omitted or empty secondary script is `other: nil`; an empty bonus script
    registers nothing. Rate and duration stay expressions, so the zero
    rejection and the rate cap happen at evaluation.

  A program that compiles to zero instructions (script was only assignments) yields
  `{:ok, []}`, which the importer stores as no `on_equip`.
  """

  alias Aesir.ZoneServer.Mmo.BattleFlag
  alias Aesir.ZoneServer.Mmo.Combat.BattleFlags
  alias Aesir.ZoneServer.Mmo.Element
  alias Aesir.ZoneServer.Mmo.ItemManagement.EquipScript
  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.BonusKeys
  alias Aesir.ZoneServer.Mmo.ItemManagement.RathenaScript.Resolver
  alias Aesir.ZoneServer.Npc.Transpiler.Parser
  alias Aesir.ZoneServer.Npc.Transpiler.Resolver, as: NpcResolver

  @typedoc "The hook a script runs as: `Script`, `EquipScript` or `UnEquipScript`."
  @type context :: :equip | :put_on | :unequip
  @typep compile_context :: context() | :autobonus_primary | :autobonus_secondary
  @type detail :: term()
  @type param :: atom() | integer() | {atom() | integer(), non_neg_integer()}
  @type dest :: atom() | {atom(), param()} | {atom(), integer(), atom()}

  @arith_ops [:+, :-, :*, :/]
  @element_all_id 10
  @compare_ops [:>, :<, :>=, :<=, :==, :!=]
  @logic_ops [:&&, :||]
  @map_flags %{
    "mf_pvp" => :pvp,
    "mf_pvp_noparty" => :pvp_noparty,
    "mf_pvp_noguild" => :pvp_noguild
  }
  @normal_vanish_flag BattleFlags.fill_battle(BattleFlag.id(:normal))

  @type env :: %{String.t() => EquipScript.expr()}

  @spec generate([tuple()]) ::
          {:ok, EquipScript.program()} | {:error, {:unsupported, detail()}}
  def generate(stmts) when is_list(stmts), do: generate(stmts, :equip)

  @spec generate([tuple()], context()) ::
          {:ok, EquipScript.program()} | {:error, {:unsupported, detail()}}
  def generate(stmts, context) when is_list(stmts) and context in [:equip, :put_on, :unequip] do
    with {:ok, {instrs, _env}} <- reduce(unblock_all(stmts), %{}, context) do
      {:ok, instrs}
    end
  end

  @spec unblock_all([tuple()]) :: [tuple()]
  defp unblock_all(stmts), do: Enum.flat_map(stmts, &unblock/1)

  defp unblock({:block, stmts}), do: unblock_all(stmts)
  defp unblock(stmt), do: [stmt]

  # Threads the transpile-time variable environment through a statement list,
  # returning the emitted instructions and the resulting environment.
  @spec reduce([tuple()], env(), compile_context()) ::
          {:ok, {[EquipScript.instr()], env()}} | {:error, {:unsupported, detail()}}
  defp reduce(stmts, env, context) do
    Enum.reduce_while(stmts, {:ok, {[], env}}, fn stmt, {:ok, {acc, env}} ->
      case step(stmt, env, context) do
        {:ok, {instrs, env}} -> {:cont, {:ok, {acc ++ instrs, env}}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  # A `.@var` assignment binds an input-pure expression and emits nothing; an
  # `if` folds its branch environments back together (`merge_envs/4`); every
  # other statement compiles to instructions and leaves the environment as-is.
  @spec step(tuple(), env(), compile_context()) ::
          {:ok, {[EquipScript.instr()], env()}} | {:error, {:unsupported, detail()}}
  defp step({:assign, {:var, :local, name, :int}, ast}, env, _context) do
    with {:ok, expr} <- compile_expr(ast, env) do
      {:ok, {[], Map.put(env, name, expr)}}
    end
  end

  defp step({:if, cond_expr, then_stmts, else_stmts}, env, context) do
    with {:ok, condition} <- compile_cond(cond_expr, env),
         {:ok, {then_instrs, then_env}} <- reduce(unblock_all(then_stmts), env, context),
         {:ok, {else_instrs, else_env}} <- reduce(unblock_all(else_stmts), env, context) do
      merged = merge_envs(env, condition, then_env, else_env)
      # An `if` whose branches emit nothing existed only to conditionally assign
      # a variable; that effect is already captured in `merged`, so it needs no
      # runtime instruction.
      instrs =
        if then_instrs == [] and else_instrs == [],
          do: [],
          else: [{:if, condition, then_instrs, else_instrs}]

      {:ok, {instrs, merged}}
    end
  end

  defp step({:for, inits, cond_ast, steps, body}, env, context) do
    stmts = unblock_all(body)

    with :ok <- counters_untouched(stmts, inits),
         {:ok, iterations, final} <- unroll(inits, cond_ast, steps),
         {:ok, {instrs, env}} <-
           reduce(Enum.flat_map(iterations, &substitute(stmts, &1)), env, context) do
      {:ok, {instrs, Map.merge(env, final)}}
    end
  end

  defp step(stmt, env, context) do
    with {:ok, instrs} <- compile_instrs(stmt, env, context) do
      {:ok, {instrs, env}}
    end
  end

  @max_unrolled_iterations 256

  # A `for` loop whose counters start, test and step on transpile-time
  # constants unrolls into one copy of its body per iteration, each with the
  # counters substituted by their integer values; the counters keep their final
  # values afterwards. Any other loop is unsupported.
  @spec unroll([tuple()], term(), [tuple()]) ::
          {:ok, [%{String.t() => integer()}], %{String.t() => integer()}}
          | {:error, {:unsupported, detail()}}
  defp unroll(inits, cond_ast, steps) do
    with {:ok, bindings} <- run_assigns(inits, %{}) do
      unroll_from(bindings, cond_ast, steps, [])
    end
  end

  defp unroll_from(_bindings, _cond_ast, _steps, acc)
       when length(acc) > @max_unrolled_iterations,
       do: unsupported({:statement, :for_too_long})

  defp unroll_from(bindings, cond_ast, steps, acc) do
    case const_value(cond_ast, bindings) do
      {:ok, 0} ->
        {:ok, Enum.reverse(acc), bindings}

      {:ok, _true} ->
        with {:ok, next} <- run_assigns(steps, bindings),
             do: unroll_from(next, cond_ast, steps, [bindings | acc])

      :error ->
        unsupported({:statement, :for})
    end
  end

  defp run_assigns(assigns, bindings) do
    Enum.reduce_while(assigns, {:ok, bindings}, fn
      {:assign, {:var, :local, name, :int}, ast}, {:ok, bindings} ->
        case const_value(ast, bindings) do
          {:ok, value} -> {:cont, {:ok, Map.put(bindings, name, value)}}
          :error -> {:halt, unsupported({:statement, :for})}
        end

      _other, _acc ->
        {:halt, unsupported({:statement, :for})}
    end)
  end

  @const_ops [:+, :-, :*, :<, :<=, :>, :>=, :==, :!=]

  defp const_value({:int, n}, _bindings), do: {:ok, n}
  defp const_value({:var, :local, name, :int}, bindings), do: Map.fetch(bindings, name)

  defp const_value({:name, const}, _bindings) do
    case Resolver.resolve_element(const) do
      {:ok, :all} -> {:ok, @element_all_id}
      {:ok, element} -> {:ok, Element.id(element)}
      _ -> :error
    end
  end

  defp const_value({:bin, op, lhs, rhs}, bindings) when op in @const_ops do
    with {:ok, l} <- const_value(lhs, bindings),
         {:ok, r} <- const_value(rhs, bindings),
         do: {:ok, const_op(op, l, r)}
  end

  defp const_value(_ast, _bindings), do: :error

  defp const_op(op, l, r) when op in [:+, :-, :*], do: apply(Kernel, op, [l, r])
  defp const_op(op, l, r), do: if(apply(Kernel, op, [l, r]), do: 1, else: 0)

  defp counters_untouched(stmts, inits) do
    counters = for {:assign, {:var, :local, name, :int}, _} <- inits, do: name

    if assigns_any?(stmts, counters), do: unsupported({:statement, :for}), else: :ok
  end

  defp assigns_any?({:assign, {:var, :local, name, _type}, _ast}, counters),
    do: name in counters

  defp assigns_any?(list, counters) when is_list(list),
    do: Enum.any?(list, &assigns_any?(&1, counters))

  defp assigns_any?(tuple, counters) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> assigns_any?(counters)

  defp assigns_any?(_other, _counters), do: false

  defp substitute({:var, :local, name, :int} = var, bindings) do
    case Map.fetch(bindings, name) do
      {:ok, value} -> {:int, value}
      :error -> var
    end
  end

  defp substitute(list, bindings) when is_list(list),
    do: Enum.map(list, &substitute(&1, bindings))

  defp substitute(tuple, bindings) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> substitute(bindings) |> List.to_tuple()

  defp substitute(other, _bindings), do: other

  # Merges the two branch environments back into the pre-`if` environment: a
  # variable an `if` may have reassigned takes the branch-selecting ternary
  # `cond ? then_value : else_value` at every later use. An unset side reads the
  # pre-`if` value, or `0` when the variable did not exist yet. Variables neither
  # branch touched are left as they were, and a variable both branches set to the
  # same value skips the ternary.
  @spec merge_envs(env(), EquipScript.condition(), env(), env()) :: env()
  defp merge_envs(base_env, condition, then_env, else_env) do
    [then_env, else_env]
    |> Enum.flat_map(&Map.keys/1)
    |> Enum.uniq()
    |> Enum.filter(fn key ->
      Map.get(then_env, key) != Map.get(base_env, key) or
        Map.get(else_env, key) != Map.get(base_env, key)
    end)
    |> Enum.reduce(base_env, fn key, env ->
      then_value = branch_value(then_env, base_env, key)
      else_value = branch_value(else_env, base_env, key)

      merged =
        if then_value == else_value,
          do: then_value,
          else: {:ternary, condition, then_value, else_value}

      Map.put(env, key, merged)
    end)
  end

  @spec branch_value(env(), env(), String.t()) :: EquipScript.expr()
  defp branch_value(branch_env, base_env, key) do
    case Map.fetch(branch_env, key) do
      {:ok, value} -> value
      :error -> Map.get(base_env, key, 0)
    end
  end

  # A statement normally compiles to exactly one instruction; pair keys expand
  # to two. Normalizing here keeps both fold points list-shaped without every
  # `compile_instr/2` clause having to wrap itself.
  @spec compile_instrs(tuple(), env(), compile_context()) ::
          {:ok, [EquipScript.instr()]} | {:error, {:unsupported, detail()}}
  defp compile_instrs(stmt, env, context) do
    case compile_context_instr(normalize_command_name(stmt), env, context) do
      {:ok, instrs} when is_list(instrs) -> {:ok, instrs}
      {:ok, instr} -> {:ok, [instr]}
      {:error, _} = error -> error
    end
  end

  defp normalize_command_name({:cmd, name, args}),
    do: {:cmd, String.downcase(name), args}

  defp normalize_command_name(stmt), do: stmt

  @autobonus_commands ~w(autobonus autobonus2 autobonus3)
  @pet_autobonus_commands ~w(petautobonus petautobonus2 petautobonus3)
  @all_autobonus_commands @autobonus_commands ++ @pet_autobonus_commands
  @nested_contexts [:autobonus_primary, :autobonus_secondary]
  @nested_cosmetics ~w(specialeffect2 active_transform showscript)

  defp compile_context_instr({:cmd, name, args}, env, context)
       when name in @autobonus_commands and context in [:equip, :put_on, :unequip],
       do: compile_autobonus(name, args, env)

  defp compile_context_instr({:cmd, name, args}, env, :equip)
       when name in @pet_autobonus_commands,
       do: compile_pet_autobonus(name, args, env)

  defp compile_context_instr({:cmd, name, _args}, _env, context)
       when name in @all_autobonus_commands and context in @nested_contexts,
       do: unsupported({:recursive_autobonus, name})

  defp compile_context_instr({:cmd, "sc_start", args}, env, context)
       when context in [:equip, :put_on, :unequip | @nested_contexts],
       do: compile_status_start(args, env)

  defp compile_context_instr({:cmd, "sc_end", args}, _env, context)
       when context in [:put_on, :unequip | @nested_contexts],
       do: compile_status_end(args)

  defp compile_context_instr({:cmd, "hateffect", args}, _env, _context),
    do: compile_hat_effect(args)

  defp compile_context_instr({:cmd, "heal", args}, env, context)
       when context in [:put_on, :unequip | @nested_contexts],
       do: compile_heal(args, env)

  defp compile_context_instr({:cmd, name, _args}, _env, context)
       when name in @nested_cosmetics and context in @nested_contexts,
       do: {:ok, []}

  defp compile_context_instr(stmt, env, context)
       when context in [:equip, :put_on, :unequip, :autobonus_primary],
       do: compile_instr(stmt, env)

  defp compile_context_instr({:cmd, name, _args}, _env, _context),
    do: unsupported({:unsupported_command, name})

  defp compile_context_instr(other, _env, _context), do: unsupported({:statement, other})

  defp compile_autobonus(name, [primary, rate, duration], env)
       when name in ["autobonus", "autobonus2"] do
    compile_battle_autobonus(name, primary, rate, duration, {:int, 0}, nil, env)
  end

  defp compile_autobonus(name, [primary, rate, duration, flag], env)
       when name in ["autobonus", "autobonus2"] do
    compile_battle_autobonus(name, primary, rate, duration, flag, nil, env)
  end

  defp compile_autobonus(name, [primary, rate, duration, flag, secondary], env)
       when name in ["autobonus", "autobonus2"] do
    compile_battle_autobonus(name, primary, rate, duration, flag, secondary, env)
  end

  defp compile_autobonus("autobonus3", [primary, rate, duration, skill], env) do
    compile_skill_autobonus(primary, rate, duration, skill, nil, env)
  end

  defp compile_autobonus("autobonus3", [primary, rate, duration, skill, secondary], env) do
    compile_skill_autobonus(primary, rate, duration, skill, secondary, env)
  end

  defp compile_autobonus(name, args, _env), do: unsupported({:autobonus_shape, name, args})

  defp compile_battle_autobonus(
         name,
         primary_ast,
         rate_ast,
         duration_ast,
         flag_ast,
         secondary_ast,
         env
       ) do
    with {:ok, primary} <- compile_nested(primary_ast, env, :autobonus_primary, name),
         {:ok, secondary} <- compile_optional_nested(secondary_ast, env, name),
         {:ok, rate} <- compile_expr(rate_ast, env),
         {:ok, duration} <- compile_expr(duration_ast, env),
         {:ok, flag} <- resolve_autobonus_flag(flag_ast) do
      spec = %{
        trigger: autobonus_trigger(name),
        battle_flag: BattleFlags.fill_battle(flag),
        primary: primary,
        secondary: secondary
      }

      {:ok, {:autobonus, spec, rate, duration}}
    end
  end

  defp compile_skill_autobonus(
         primary_ast,
         rate_ast,
         duration_ast,
         skill_ast,
         secondary_ast,
         env
       ) do
    with {:ok, primary} <-
           compile_nested(primary_ast, env, :autobonus_primary, "autobonus3"),
         {:ok, secondary} <- compile_optional_nested(secondary_ast, env, "autobonus3"),
         {:ok, rate} <- compile_expr(rate_ast, env),
         {:ok, duration} <- compile_expr(duration_ast, env),
         {:ok, skill_id} <- resolve_skill_ref(skill_ast) do
      spec = %{
        trigger: {:on_skill, skill_id},
        battle_flag: 0,
        primary: primary,
        secondary: secondary
      }

      {:ok, {:autobonus, spec, rate, duration}}
    end
  end

  # The `petautobonus` command refuses an empty bonus script, so it registers nothing.
  defp compile_pet_autobonus(_name, [{:str, ""} | _rest], _env), do: {:ok, []}

  defp compile_pet_autobonus(name, [bonus, rate, duration | rest], env)
       when name in ["petautobonus", "petautobonus2"] and length(rest) <= 2 do
    {flag_ast, other_ast} =
      case rest do
        [] -> {{:int, 0}, nil}
        [flag] -> {flag, nil}
        [flag, other] -> {flag, other}
      end

    with {:ok, flag} <- resolve_autobonus_flag(flag_ast) do
      trigger = if name == "petautobonus", do: :attack, else: :when_hit
      head = %{trigger: trigger, battle_flag: BattleFlags.fill_battle(flag)}
      compile_pet_autobonus_instr(head, {bonus, rate, duration, other_ast}, env, name)
    end
  end

  defp compile_pet_autobonus("petautobonus3" = name, [bonus, rate, duration, skill | rest], env)
       when length(rest) <= 1 do
    with {:ok, skill_id} <- resolve_skill_ref(skill) do
      head = %{trigger: {:on_skill, skill_id}, battle_flag: 0}
      compile_pet_autobonus_instr(head, {bonus, rate, duration, List.first(rest)}, env, name)
    end
  end

  defp compile_pet_autobonus(name, args, _env), do: unsupported({:autobonus_shape, name, args})

  defp compile_pet_autobonus_instr(
         head,
         {bonus_ast, rate_ast, duration_ast, other_ast},
         env,
         name
       ) do
    with {:ok, bonus} <- compile_nested(bonus_ast, env, :autobonus_primary, name),
         {:ok, other} <- compile_pet_other(other_ast, env, name),
         {:ok, rate} <- compile_expr(rate_ast, env),
         {:ok, duration} <- compile_expr(duration_ast, env) do
      spec = Map.merge(head, %{bonus: bonus, other: other})
      {:ok, {:pet_autobonus, spec, rate, duration}}
    end
  end

  defp compile_pet_other(nil, _env, _name), do: {:ok, nil}
  defp compile_pet_other({:str, ""}, _env, _name), do: {:ok, nil}
  defp compile_pet_other(ast, env, name), do: compile_nested(ast, env, :autobonus_secondary, name)

  defp compile_optional_nested(nil, _env, _outer_command), do: {:ok, []}

  defp compile_optional_nested(ast, env, outer_command),
    do: compile_nested(ast, env, :autobonus_secondary, outer_command)

  defp autobonus_trigger("autobonus"), do: :attack
  defp autobonus_trigger("autobonus2"), do: :when_hit

  defp resolve_autobonus_flag({:int, 0}), do: {:ok, 0}
  defp resolve_autobonus_flag(ast), do: resolve_flag(:battle, ast)

  defp compile_status_start([{:name, symbol}, duration_ast, value_ast], env) do
    with {:ok, status} <- resolve(&Resolver.resolve_status/1, symbol),
         {:ok, duration} <- compile_status_duration(duration_ast, env),
         {:ok, value} <- compile_expr(value_ast, env) do
      {:ok, {:status_start, status, duration, value}}
    end
  end

  defp compile_status_start(args, _env), do: unsupported({:status_start_shape, args})

  defp compile_status_end([{:name, symbol}]) do
    with {:ok, status} <- resolve(&Resolver.resolve_ended_status/1, symbol),
         do: {:ok, {:status_end, status}}
  end

  defp compile_status_end(args), do: unsupported({:status_end_shape, args})

  defp compile_hat_effect([{:name, symbol}, {:name, flag}])
       when flag in ["true", "false"] do
    with {:ok, id} <- resolve(&Resolver.resolve_hat_effect/1, symbol),
         do: {:ok, {:hat_effect, id, flag == "true"}}
  end

  defp compile_hat_effect(args), do: unsupported({:hat_effect_shape, args})

  defp compile_heal([hp_ast, sp_ast], env) do
    with {:ok, hp} <- compile_expr(hp_ast, env),
         {:ok, sp} <- compile_expr(sp_ast, env) do
      {:ok, {:heal, hp, sp}}
    end
  end

  defp compile_heal(args, _env), do: unsupported({:heal_shape, args})

  defp compile_status_duration({:name, symbol}, _env) do
    if String.upcase(symbol) == "INFINITE_TICK",
      do: {:ok, :infinite},
      else: unsupported({:expression, {:name, symbol}})
  end

  defp compile_status_duration(ast, env), do: compile_expr(ast, env)

  defp compile_nested(source_ast, env, context, outer_command) do
    with {:ok, {source, nested_env}} <- compile_nested_source(source_ast, env),
         do: parse_nested(source, nested_env, context, outer_command)
  end

  defp parse_nested(source, env, context, outer_command) do
    case Parser.parse_body(source) do
      {:ok, stmts} ->
        with {:ok, {instrs, _env}} <- reduce(unblock_all(stmts), env, context),
             do: {:ok, instrs}

      {:error, reason} ->
        unsupported({:nested_parse_error, outer_command, reason})
    end
  end

  defp compile_nested_source({:str, source}, _env), do: {:ok, {source, %{}}}

  defp compile_nested_source(ast, env) do
    if nested_string?(ast) do
      literal_source = collect_literal_source(ast)

      with {:ok, {source, nested_env, _index}} <-
             build_nested_source(ast, env, literal_source, 0),
           do: {:ok, {source, nested_env}}
    else
      unsupported({:expression, ast})
    end
  end

  defp collect_literal_source({:str, source}), do: source

  defp collect_literal_source({:bin, :+, left, right}),
    do: collect_literal_source(left) <> collect_literal_source(right)

  defp collect_literal_source(_ast), do: ""

  defp build_nested_source({:str, source}, _env, _literal_source, index),
    do: {:ok, {source, %{}, index}}

  defp build_nested_source({:bin, :+, left, right} = ast, env, literal_source, index) do
    if nested_string?(ast) do
      with {:ok, {left_source, left_env, index}} <-
             build_nested_source(left, env, literal_source, index),
           {:ok, {right_source, right_env, index}} <-
             build_nested_source(right, env, literal_source, index) do
        {:ok, {left_source <> right_source, Map.merge(left_env, right_env), index}}
      end
    else
      inject_nested_expr(ast, env, literal_source, index)
    end
  end

  defp build_nested_source(ast, env, literal_source, index),
    do: inject_nested_expr(ast, env, literal_source, index)

  defp inject_nested_expr(ast, env, literal_source, index) do
    with {:ok, expr} <- compile_expr(ast, env) do
      {name, next_index} = next_placeholder(literal_source, index)
      {:ok, {".@#{name}", %{name => expr}, next_index}}
    end
  end

  defp next_placeholder(literal_source, index) do
    name = "__aesir_nested_#{index}"

    if String.contains?(literal_source, name),
      do: next_placeholder(literal_source, index + 1),
      else: {name, index + 1}
  end

  defp nested_string?({:str, _source}), do: true
  defp nested_string?({:bin, :+, left, right}), do: nested_string?(left) or nested_string?(right)
  defp nested_string?(_ast), do: false

  @spec compile_instr(tuple(), %{String.t() => EquipScript.expr()}) ::
          {:ok, EquipScript.instr() | [EquipScript.instr()]}
          | {:error, {:unsupported, detail()}}
  defp compile_instr({:cmd, "bonus", [{:name, key}, arg]}, env) do
    case BonusKeys.value_schema(key) do
      {:ok, schema} ->
        compile_value_bonus(schema, arg)

      :error ->
        case BonusKeys.flag_param_schema(key) do
          {:ok, schema} -> compile_flag_param_bonus(schema, arg)
          :error -> compile_amount_bonus(key, arg, env)
        end
    end
  end

  # The argument-less form is rAthena's boolean-flag idiom
  # (`bonus bUnbreakableWeapon;`) - the value is implicitly 1.
  defp compile_instr({:cmd, "bonus", [{:name, key}]}, env),
    do: compile_amount_bonus(key, {:int, 1}, env)

  defp compile_instr({:cmd, "bonus", args}, _env), do: unsupported({:bonus_shape, args})

  defp compile_instr({:cmd, "bonus2", [{:name, key}, first_arg, second_arg]}, env) do
    cond do
      match?({:ok, _schema}, BonusKeys.vanish_schema(key)) ->
        {:ok, schema} = BonusKeys.vanish_schema(key)
        compile_vanish(schema, first_arg, second_arg, @normal_vanish_flag, env)

      match?({:ok, _dest}, BonusKeys.paired_choice_destination(key)) ->
        {:ok, dest} = BonusKeys.paired_choice_destination(key)
        compile_paired_choice(dest, first_arg, second_arg, env)

      match?({:ok, _schema}, BonusKeys.pair_schema(key)) ->
        {:ok, schema} = BonusKeys.pair_schema(key)
        compile_pair_bonus(schema, first_arg, second_arg, env)

      match?({:ok, _family}, BonusKeys.interval_family(key)) ->
        {:ok, family} = BonusKeys.interval_family(key)
        compile_interval_bonus(family, first_arg, second_arg, env)

      true ->
        compile_param_bonus(key, first_arg, second_arg, env)
    end
  end

  defp compile_instr({:cmd, "bonus2", args}, _env), do: unsupported({:bonus_shape, args})

  # A `bonus3` key whose third argument is a trigger-condition flag has the same
  # leading `param, amount` pair as its `bonus2` form; it reuses that key's param
  # schema and folds the flag into the destination, so the bonus applies only to
  # attacks of the flagged kind. Every other `bonus3` shape stays unsupported.
  defp compile_instr({:cmd, "bonus3", [{:name, key}, first_ast, second_ast, third_ast]}, env) do
    cond do
      BonusKeys.defender_proc_arity(key) == {:ok, 2} ->
        compile_defender_proc(key, first_ast, second_ast, third_ast, nil, env)

      match?({:ok, _schema}, BonusKeys.vanish_schema(key)) ->
        with {:ok, schema} <- BonusKeys.vanish_schema(key),
             {:ok, flag} <- resolve_flag(:battle, third_ast) do
          compile_vanish(schema, first_ast, second_ast, BattleFlags.fill_battle(flag), env)
        end

      match?({:ok, _schema}, BonusKeys.race_vanish_schema(key)) ->
        compile_race_vanish(key, first_ast, second_ast, third_ast, env)

      BonusKeys.bonus3_drop_key?(key) ->
        compile_drop_bonus3(key, first_ast, second_ast, third_ast, env)

      match?({:ok, _kind}, BonusKeys.flag_kind(key)) ->
        compile_flagged_bonus(key, first_ast, second_ast, third_ast, env)

      match?({:ok, _trigger}, BonusKeys.auto_cast_trigger(key)) ->
        # `bonus3 bAutoSpell,sk,lv,rate` - no flag or force argument at all.
        compile_auto_cast(key, first_ast, second_ast, third_ast, {:int, 0}, :implicit, env)

      match?({:ok, _family}, BonusKeys.on_skill_status_family(key)) ->
        compile_on_skill_status(key, first_ast, second_ast, third_ast, env)

      true ->
        unsupported({:unsupported_command, "bonus3"})
    end
  end

  # `bonus4 bAutoSpell,sk,lv,rate,force` adds the force argument (cast on self
  # or on the other party, random level); the battle flag stays the default.
  defp compile_instr(
         {:cmd, "bonus4", [{:name, key}, skill_ast, level_ast, rate_ast, force_ast]},
         env
       ) do
    case BonusKeys.auto_cast_trigger(key) do
      # `bonus4 bAutoSpellOnSkill,src,sk,lv,rate` - the leading argument names
      # the skill whose use triggers the proc, so the rest shifts along.
      {:ok, :on_skill} ->
        compile_auto_cast_on_skill(key, skill_ast, level_ast, rate_ast, force_ast, :implicit, env)

      {:ok, _trigger} ->
        compile_auto_cast(key, skill_ast, level_ast, rate_ast, {:int, 0}, force_ast, env)

      :error ->
        compile_bonus4_non_autocast(
          key,
          skill_ast,
          level_ast,
          rate_ast,
          force_ast,
          env
        )
    end
  end

  # `bonus5 bAutoSpell,sk,lv,rate,bf,force` is the complete form: it names the
  # attack kinds that trigger the proc as well as the force argument.
  defp compile_instr(
         {:cmd, "bonus5", [{:name, key}, skill_ast, level_ast, rate_ast, flag_ast, force_ast]},
         env
       ) do
    case BonusKeys.auto_cast_trigger(key) do
      # `bonus5 bAutoSpellOnSkill,src,sk,lv,rate,force`.
      {:ok, :on_skill} ->
        compile_auto_cast_on_skill(key, skill_ast, level_ast, rate_ast, flag_ast, force_ast, env)

      {:ok, _trigger} ->
        compile_auto_cast(key, skill_ast, level_ast, rate_ast, flag_ast, force_ast, env)

      :error ->
        unsupported({:unsupported_command, "bonus5"})
    end
  end

  # `skill <skill id>,<level>{,<flag>}` grants a castable skill while the item is
  # worn. The optional trigger flag is dropped: in an equip context the grant is
  # always the worn-item temporary skill. The level is an ordinary amount
  # expression and the skill id resolves like a `bonus2` skill param (a constant
  # name, a quoted name, or a literal id).
  defp compile_instr({:cmd, "skill", [skill_ast, level_ast]}, env),
    do: compile_grant_skill(skill_ast, level_ast, env)

  defp compile_instr({:cmd, "skill", [skill_ast, level_ast, _flag]}, env),
    do: compile_grant_skill(skill_ast, level_ast, env)

  defp compile_instr({:cmd, name, _args}, _env), do: unsupported({:unsupported_command, name})
  defp compile_instr(other, _env), do: unsupported({:statement, other})

  defp compile_bonus4_non_autocast(key, first_ast, second_ast, third_ast, fourth_ast, env) do
    case BonusKeys.status_duration_family(key) do
      {:ok, duration_family} ->
        compile_flagged_duration_bonus(
          key,
          first_ast,
          second_ast,
          third_ast,
          fourth_ast,
          duration_family,
          env
        )

      :error ->
        if BonusKeys.defender_proc_arity(key) == {:ok, 3} do
          compile_defender_proc(key, first_ast, second_ast, third_ast, fourth_ast, env)
        else
          unsupported({:unsupported_command, "bonus4"})
        end
    end
  end

  @spec compile_defender_proc(
          String.t(),
          term(),
          term(),
          term(),
          term() | nil,
          env()
        ) :: {:ok, [EquipScript.instr()]} | {:error, {:unsupported, detail()}}
  defp compile_defender_proc(key, race_ast, rate_ast, duration_ast, value_ast, env) do
    with {:ok, schema} <- BonusKeys.defender_proc_schema(key),
         {:ok, {_family, race}} <- resolve_param(%{family: schema.rate, param: :race}, race_ast),
         {:ok, rate} <- compile_expr(rate_ast, env),
         {:ok, duration} <- compile_expr(duration_ast, env),
         {:ok, value} <- compile_optional_expr(value_ast, env) do
      instructions = [
        {:bonus, {schema.rate, race}, rate},
        {:bonus, {schema.duration, race}, duration}
      ]

      value_instruction =
        if value == nil, do: [], else: [{:bonus, {schema.value, race}, value}]

      {:ok, instructions ++ value_instruction}
    end
  end

  defp compile_optional_expr(nil, _env), do: {:ok, nil}
  defp compile_optional_expr(ast, env), do: compile_expr(ast, env)

  @spec compile_vanish(
          %{rate: atom(), percent: atom()},
          term(),
          term(),
          non_neg_integer(),
          env()
        ) :: {:ok, [EquipScript.instr()]} | {:error, {:unsupported, detail()}}
  defp compile_vanish(schema, rate_ast, percent_ast, flag, env) do
    with {:ok, rate} <- compile_expr(rate_ast, env),
         {:ok, percent} <- compile_expr(percent_ast, env) do
      {:ok,
       [
         {:bonus, {schema.rate, flag}, rate},
         {:bonus, {schema.percent, flag}, percent}
       ]}
    end
  end

  @spec compile_race_vanish(String.t(), term(), term(), term(), env()) ::
          {:ok, [EquipScript.instr()]} | {:error, {:unsupported, detail()}}
  defp compile_race_vanish(key, race_ast, rate_ast, percent_ast, env) do
    with {:ok, schema} <- BonusKeys.race_vanish_schema(key),
         {:ok, {_family, race}} <- resolve_param(%{family: schema.rate, param: :race}, race_ast),
         {:ok, rate} <- compile_expr(rate_ast, env),
         {:ok, percent} <- compile_expr(percent_ast, env) do
      {:ok,
       [
         {:bonus, {schema.rate, race}, rate},
         {:bonus, {schema.percent, race}, percent}
       ]}
    end
  end

  # A bonus item drop gated on the mob that died: `bAddMonsterDropItem` gates on
  # its race, `bAddMonsterIdDropItem` on one specific monster id. The item id is
  # a verbatim positive literal and the chance an amount expression. Emits a
  # three-element `{family, item_id, gate}` destination the loot roll reads only
  # when the slain mob matches. The `RC_Boss` sentinel is not a real race and is
  # unsupported.
  @spec compile_drop_bonus3(String.t(), term(), term(), term(), %{
          String.t() => EquipScript.expr()
        }) :: {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_drop_bonus3(key, item_ast, gate_ast, amount_ast, env) do
    with {:ok, {family, gate_kind}} <- drop_schema(key),
         {:ok, item_id} <- drop_item_id(item_ast),
         {:ok, gate} <- resolve_drop_gate(gate_kind, gate_ast),
         {:ok, expr} <- compile_expr(amount_ast, env) do
      {:ok, {:bonus, {family, item_id, gate}, expr}}
    end
  end

  @spec drop_schema(String.t()) ::
          {:ok, {atom(), :race | :monster}} | {:error, {:unsupported, detail()}}
  defp drop_schema(key) do
    case BonusKeys.bonus3_drop_schema(key) do
      {:ok, schema} -> {:ok, schema}
      :error -> unsupported({:unknown_bonus_key, key})
    end
  end

  # The gate is either a named/numeric race or, for the by-monster key, a bare
  # monster id kept verbatim - the same spirit as the item id, and not validated
  # against the mob catalog at transpile time.
  @spec resolve_drop_gate(:race | :monster, term()) ::
          {:ok, atom() | pos_integer()} | {:error, {:unsupported, detail()}}
  defp resolve_drop_gate(:race, ast), do: resolve_drop_race(ast)
  defp resolve_drop_gate(:monster, {:int, id}) when id > 0, do: {:ok, id}
  defp resolve_drop_gate(:monster, other), do: unsupported({:unresolved_param, other})

  @spec drop_item_id(term()) :: {:ok, pos_integer()} | {:error, {:unsupported, detail()}}
  defp drop_item_id({:int, id}) when id > 0, do: {:ok, id}
  defp drop_item_id(other), do: unsupported({:unresolved_param, other})

  @spec resolve_drop_race(term()) :: {:ok, atom()} | {:error, {:unsupported, detail()}}
  defp resolve_drop_race({kind, value}) when kind in [:name, :int] do
    case resolve(&Resolver.resolve_race/1, value) do
      {:ok, {:class, :boss}} -> unsupported({:unresolved_param, value})
      {:ok, race} -> {:ok, race}
      {:error, _} = error -> error
    end
  end

  defp resolve_drop_race(other), do: unsupported({:unresolved_param, other})

  @spec compile_grant_skill(term(), term(), %{String.t() => EquipScript.expr()}) ::
          {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_grant_skill(skill_ast, level_ast, env) do
    with {:ok, id} <- resolve_skill_ref(skill_ast),
         {:ok, expr} <- compile_expr(level_ast, env) do
      {:ok, {:grant_skill, id, expr}}
    end
  end

  # Resolves a skill reference in the shapes the corpus uses for skill ids: a
  # constant name (`SM_BASH`), a quoted name (`"SM_BASH"`), or a literal id.
  @spec resolve_skill_ref(term()) :: {:ok, pos_integer()} | {:error, {:unsupported, detail()}}
  defp resolve_skill_ref({:name, const}), do: resolve(&Resolver.resolve_skill/1, const)
  defp resolve_skill_ref({:str, name}), do: resolve(&Resolver.resolve_skill/1, name)
  defp resolve_skill_ref({:int, id}), do: resolve(&Resolver.resolve_skill/1, id)
  defp resolve_skill_ref(other), do: unsupported({:unresolved_param, other})

  @spec compile_param_bonus(String.t(), term(), term(), %{String.t() => EquipScript.expr()}) ::
          {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_param_bonus(key, param_ast, amount, env) do
    with {:ok, schema} <- param_schema(key),
         {:ok, dest} <- resolve_param(schema, param_ast),
         {:ok, expr} <- compile_expr(amount, env) do
      {:ok, {:bonus, dest, expr}}
    end
  end

  # A flagged key resolves its leading `param, amount` pair exactly like its
  # `bonus2` form and folds the trigger-condition flag into the destination:
  # `{family, {param, flag}}`. The flag is normalized at transpile time — the
  # axes the script left unnamed take their defaults — so the runtime match is a
  # plain per-axis intersection and the stored flag is always complete.
  @spec compile_flagged_bonus(String.t(), term(), term(), term(), %{
          String.t() => EquipScript.expr()
        }) :: {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_flagged_bonus(key, param_ast, amount_ast, flag_ast, env) do
    with {:ok, kind} <- flag_kind(key),
         {:ok, schema} <- param_schema(key),
         {:ok, dest} <- resolve_param(schema, param_ast),
         {:ok, flag} <- resolve_flag(kind, flag_ast),
         {:ok, expr} <- compile_expr(amount_ast, env) do
      {:ok, {:bonus, flagged_dest(dest, fill_flag(kind, flag)), expr}}
    end
  end

  @spec compile_flagged_duration_bonus(
          String.t(),
          term(),
          term(),
          term(),
          term(),
          atom(),
          %{String.t() => EquipScript.expr()}
        ) :: {:ok, [EquipScript.instr()]} | {:error, {:unsupported, detail()}}
  defp compile_flagged_duration_bonus(
         key,
         param_ast,
         amount_ast,
         flag_ast,
         duration_ast,
         duration_family,
         env
       ) do
    with {:ok, {:bonus, {family, param}, amount}} <-
           compile_flagged_bonus(key, param_ast, amount_ast, flag_ast, env),
         {:ok, duration} <- compile_expr(duration_ast, env) do
      {:ok,
       [
         {:bonus, {family, param}, amount},
         {:bonus, {duration_family, param}, duration}
       ]}
    end
  end

  @spec flag_kind(String.t()) ::
          {:ok, :battle | :trigger} | {:error, {:unsupported, detail()}}
  defp flag_kind(key) do
    case BonusKeys.flag_kind(key) do
      {:ok, kind} -> {:ok, kind}
      :error -> unsupported({:unknown_bonus_key, key})
    end
  end

  @spec fill_flag(:battle | :trigger, non_neg_integer()) :: non_neg_integer()
  defp fill_flag(:battle, flag), do: BattleFlags.fill_battle(flag)
  defp fill_flag(:trigger, flag), do: BattleFlags.fill_trigger(flag)

  # The flag argument is a constant or an OR of constants; anything else (a
  # computed mask, a bare literal) is out of vocabulary.
  @spec resolve_flag(:battle | :trigger, term()) ::
          {:ok, non_neg_integer()} | {:error, {:unsupported, detail()}}
  defp resolve_flag(kind, {:bin, :|, lhs, rhs}) do
    with {:ok, left} <- resolve_flag(kind, lhs),
         {:ok, right} <- resolve_flag(kind, rhs) do
      {:ok, Bitwise.bor(left, right)}
    end
  end

  defp resolve_flag(:battle, {:name, const}), do: resolve(&Resolver.resolve_battle_flag/1, const)

  defp resolve_flag(:trigger, {:name, const}),
    do: resolve(&Resolver.resolve_trigger_flag/1, const)

  defp resolve_flag(_kind, other), do: unsupported({:unresolved_param, other})

  # A flag rides inside the destination's param slot, keeping the destination a
  # two-element tuple whose param widens to `{param, flag}`.
  @spec flagged_dest(dest(), non_neg_integer()) :: dest()
  defp flagged_dest({family, param}, flag), do: {family, {param, flag}}

  # An autocast bonus arms a worn item to cast a skill by itself: on the
  # wearer's landed hits (`bAutoSpell`) or on hits taken (`bAutoSpellWhenHit`).
  #
  # The skill and both flags are transpile-time constants; the level and the
  # per-mille chance stay ordinary amount expressions, so a refine- or
  # learned-level-dependent proc keeps working. The battle flag is normalized
  # here exactly like a flagged resist, over the trigger's own preset.
  @spec compile_auto_cast(
          String.t(),
          term(),
          term(),
          term(),
          term(),
          term(),
          %{String.t() => EquipScript.expr()}
        ) :: {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_auto_cast(key, skill_ast, level_ast, rate_ast, flag_ast, force_ast, env) do
    with {:ok, trigger} <- auto_cast_trigger(key),
         {:ok, skill_id} <- resolve_skill_ref(skill_ast),
         {:ok, flag} <- resolve_auto_cast_flag(flag_ast),
         {:ok, force} <- auto_cast_force(force_ast, trigger, skill_id),
         {:ok, level_expr} <- compile_expr(level_ast, env),
         {:ok, rate_expr} <- compile_expr(rate_ast, env) do
      spec = %{
        trigger: trigger,
        skill_id: skill_id,
        flag:
          BattleFlags.fill_autospell(Bitwise.bor(flag, BonusKeys.auto_cast_preset_flag(trigger))),
        force: force
      }

      {:ok, {:auto_cast, spec, level_expr, rate_expr}}
    end
  end

  # `bonus3 bAddEffOnSkill,sk,eff,n` inflicts a status when the named skill
  # lands. It carries no flag argument in the corpus, so the effect always
  # targets the victim of the skill.
  @spec compile_on_skill_status(String.t(), term(), term(), term(), %{
          String.t() => EquipScript.expr()
        }) :: {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_on_skill_status(key, skill_ast, status_ast, rate_ast, env) do
    with {:ok, family} <- on_skill_status_family(key),
         {:ok, trigger_skill} <- resolve_skill_ref(skill_ast),
         {:ok, status} <- resolve_on_skill_status(status_ast),
         {:ok, expr} <- compile_expr(rate_ast, env) do
      {:ok, {:bonus, {family, trigger_skill, status}, expr}}
    end
  end

  @spec on_skill_status_family(String.t()) ::
          {:ok, atom()} | {:error, {:unsupported, detail()}}
  defp on_skill_status_family(key) do
    case BonusKeys.on_skill_status_family(key) do
      {:ok, family} -> {:ok, family}
      :error -> unsupported({:unknown_bonus_key, key})
    end
  end

  @spec resolve_on_skill_status(term()) :: {:ok, atom()} | {:error, {:unsupported, detail()}}
  defp resolve_on_skill_status({:name, const}), do: resolve(&Resolver.resolve_eff/1, const)
  defp resolve_on_skill_status(other), do: unsupported({:unresolved_param, other})

  # An on-skill autocast is armed by the wearer casting `trigger_skill`, so it
  # carries no battle flag: what fires it is a skill use, not a kind of attack.
  @spec compile_auto_cast_on_skill(
          String.t(),
          term(),
          term(),
          term(),
          term(),
          term(),
          %{String.t() => EquipScript.expr()}
        ) :: {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_auto_cast_on_skill(
         key,
         trigger_skill_ast,
         skill_ast,
         level_ast,
         rate_ast,
         force_ast,
         env
       ) do
    with {:ok, trigger} <- auto_cast_trigger(key),
         {:ok, trigger_skill} <- resolve_skill_ref(trigger_skill_ast),
         {:ok, skill_id} <- resolve_skill_ref(skill_ast),
         {:ok, force} <- auto_cast_force(force_ast, trigger, skill_id),
         {:ok, level_expr} <- compile_expr(level_ast, env),
         {:ok, rate_expr} <- compile_expr(rate_ast, env) do
      spec = %{
        trigger: trigger,
        skill_id: skill_id,
        flag: 0,
        force: force,
        trigger_skill: trigger_skill
      }

      {:ok, {:auto_cast, spec, level_expr, rate_expr}}
    end
  end

  @spec auto_cast_trigger(String.t()) ::
          {:ok, :attack | :when_hit | :on_skill} | {:error, {:unsupported, detail()}}
  defp auto_cast_trigger(key) do
    case BonusKeys.auto_cast_trigger(key) do
      {:ok, trigger} -> {:ok, trigger}
      :error -> unsupported({:unknown_bonus_key, key})
    end
  end

  # The battle-flag argument is optional: the arities that omit it pass a
  # literal `0`, which normalizes to the trigger's defaults.
  @spec resolve_auto_cast_flag(term()) ::
          {:ok, non_neg_integer()} | {:error, {:unsupported, detail()}}
  defp resolve_auto_cast_flag({:int, 0}), do: {:ok, 0}
  defp resolve_auto_cast_flag(ast), do: resolve_flag(:battle, ast)

  # The force argument is a plain bitmask literal in the corpus rather than a
  # named constant, so a non-negative literal is the whole vocabulary; only its
  # target and random-level bits are kept. The forms without one derive the
  # target bit from the cast skill: a support or self skill stays on the
  # wearer. On-skill procs read the target bit inverted (set = the wearer).
  @target_force 1
  @force_bits 3

  @spec auto_cast_force(term(), :attack | :when_hit | :on_skill, integer()) ::
          {:ok, non_neg_integer()} | {:error, {:unsupported, detail()}}
  defp auto_cast_force({:int, force}, _trigger, _skill_id) when force >= 0,
    do: {:ok, Bitwise.band(force, @force_bits)}

  defp auto_cast_force(:implicit, :on_skill, skill_id),
    do: {:ok, if(Resolver.self_cast_skill?(skill_id), do: @target_force, else: 0)}

  defp auto_cast_force(:implicit, _trigger, skill_id),
    do: {:ok, if(Resolver.self_cast_skill?(skill_id), do: 0, else: @target_force)}

  defp auto_cast_force(other, _trigger, _skill_id), do: unsupported({:unresolved_param, other})

  # A flag-param key carries its param in the lone `bonus` argument and a fixed
  # amount in its schema, so it resolves the param exactly like a `bonus2` key
  # and emits a single summing `:bonus` into the shared `{family, param}`
  # destination.
  @spec compile_flag_param_bonus(BonusKeys.flag_schema(), term()) ::
          {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_flag_param_bonus(%{family: family, param: param, amount: amount}, param_ast) do
    with {:ok, dest} <- resolve_param(%{family: family, param: param}, param_ast) do
      {:ok, {:bonus, dest, amount}}
    end
  end

  # A periodic HP-regen/loss key `bonus2 bHPRegenRate,n,t` carries an amount and
  # an interval in milliseconds. The interval must be a positive integer literal;
  # it becomes the destination param so equal-interval contributions sum into one
  # `{family, interval}` entry the regen tick reads. A non-literal or non-positive
  # interval is unsupported.
  @spec compile_interval_bonus(atom(), term(), term(), %{String.t() => EquipScript.expr()}) ::
          {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_interval_bonus(family, value_arg, {:int, interval}, env) when interval > 0 do
    with {:ok, expr} <- compile_expr(value_arg, env) do
      {:ok, {:bonus, {family, interval}, expr}}
    end
  end

  defp compile_interval_bonus(_family, _value_arg, interval_arg, _env),
    do: unsupported({:unresolved_param, interval_arg})

  @spec compile_paired_choice(
          atom(),
          term(),
          term(),
          %{String.t() => EquipScript.expr()}
        ) :: {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_paired_choice(dest, amount_arg, rate_arg, env) do
    with {:ok, amount} <- compile_expr(amount_arg, env),
         {:ok, rate} <- compile_expr(rate_arg, env) do
      {:ok, {:paired_choice, dest, amount, rate}}
    end
  end

  # Both arguments of a pair key are amounts summing into a destination of their
  # own, so the key expands to two independent `:bonus` instructions rather than
  # an IR shape of its own.
  @spec compile_pair_bonus(
          BonusKeys.pair_schema(),
          term(),
          term(),
          %{String.t() => EquipScript.expr()}
        ) :: {:ok, [EquipScript.instr()]} | {:error, {:unsupported, detail()}}
  defp compile_pair_bonus(%{first: first_dest, second: second_dest}, first_arg, second_arg, env) do
    with {:ok, first_expr} <- compile_expr(first_arg, env),
         {:ok, second_expr} <- compile_expr(second_arg, env) do
      {:ok,
       [
         {:bonus, first_dest, scale(first_dest, first_expr)},
         {:bonus, second_dest, scale(second_dest, second_expr)}
       ]}
    end
  end

  @spec compile_amount_bonus(String.t(), term(), %{String.t() => EquipScript.expr()}) ::
          {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  defp compile_amount_bonus(key, amount, env) do
    with {:ok, dest} <- destination(key),
         {:ok, expr} <- compile_expr(amount, env) do
      value = if dest in [:no_gemstone, :restart_full_recover], do: 1, else: scale(dest, expr)
      {:ok, {:bonus, dest, value}}
    end
  end

  # Destinations whose consumer reads finer units than the script writes carry a
  # `BonusKeys.destination_scale/1` factor. Scaling the whole expression (rather
  # than a literal) keeps refine-dependent amounts correct.
  @spec scale(atom(), EquipScript.expr()) :: EquipScript.expr()
  defp scale(dest, expr) do
    case BonusKeys.destination_scale(dest) do
      1 -> expr
      factor when is_integer(expr) -> expr * factor
      factor -> {:*, expr, factor}
    end
  end

  @spec compile_value_bonus(BonusKeys.value_schema(), term()) ::
          {:ok, EquipScript.instr()} | {:error, {:unsupported, detail()}}
  # `:all` is a summing-family param (`bSubEle,Ele_All`); as a value it names
  # no single element, so it cannot be `:set`.
  defp compile_value_bonus(%{dest: dest, param: :element}, {:name, const}) do
    case resolve(&Resolver.resolve_element/1, const) do
      {:ok, :all} -> unsupported({:unresolved_param, const})
      {:ok, element} -> {:ok, {:set, dest, element}}
      {:error, _} = error -> error
    end
  end

  defp compile_value_bonus(_schema, arg), do: unsupported({:unresolved_param, arg})

  @spec destination(String.t()) :: {:ok, atom()} | {:error, {:unsupported, detail()}}
  defp destination(key) do
    case BonusKeys.destination(key) do
      {:ok, dest} -> {:ok, dest}
      :error -> unsupported({:unknown_bonus_key, key})
    end
  end

  @spec param_schema(String.t()) ::
          {:ok, BonusKeys.param_schema()} | {:error, {:unsupported, detail()}}
  defp param_schema(key) do
    case BonusKeys.param_schema(key) do
      {:ok, schema} -> {:ok, schema}
      :error -> unsupported({:unknown_bonus_key, key})
    end
  end

  @spec resolve_param(
          %{:family => atom(), :param => BonusKeys.param(), optional(atom()) => term()},
          term()
        ) :: {:ok, dest()} | {:error, {:unsupported, detail()}}
  defp resolve_param(%{family: family, param: :race}, {kind, value}) when kind in [:name, :int] do
    with {:ok, race} <- resolve(&Resolver.resolve_race/1, value), do: race_dest(family, race)
  end

  defp resolve_param(%{family: family, param: :element}, {:name, const}) do
    with {:ok, element} <- resolve(&Resolver.resolve_element/1, const),
         do: {:ok, {family, element}}
  end

  defp resolve_param(%{family: family, param: :element}, {:int, id}) do
    cond do
      id == @element_all_id -> {:ok, {family, :all}}
      id in 0..9 -> {:ok, {family, Element.from_id!(id)}}
      true -> unsupported({:unresolved_param, {:int, id}})
    end
  end

  defp resolve_param(%{family: family, param: :size}, {:name, const}) do
    with {:ok, size} <- resolve(&Resolver.resolve_size/1, const), do: {:ok, {family, size}}
  end

  defp resolve_param(%{family: family, param: :size}, {:int, id}) when id in 0..3,
    do: {:ok, {family, elem({:small, :medium, :large, :all}, id)}}

  defp resolve_param(%{family: family, param: :class}, {:name, const}) do
    with {:ok, class} <- resolve(&Resolver.resolve_mob_class/1, const), do: {:ok, {family, class}}
  end

  defp resolve_param(%{family: family, param: :skill}, {:name, const}) do
    with {:ok, id} <- resolve(&Resolver.resolve_skill/1, const), do: {:ok, {family, id}}
  end

  defp resolve_param(%{family: family, param: :skill}, {:str, name}) do
    with {:ok, id} <- resolve(&Resolver.resolve_skill/1, name), do: {:ok, {family, id}}
  end

  defp resolve_param(%{family: family, param: :skill}, {:int, id}) do
    with {:ok, id} <- resolve(&Resolver.resolve_skill/1, id), do: {:ok, {family, id}}
  end

  defp resolve_param(%{family: family, param: :status}, {:name, const}) do
    with {:ok, status} <- resolve(&Resolver.resolve_eff/1, const), do: {:ok, {family, status}}
  end

  defp resolve_param(%{family: family, param: :race2}, {kind, value})
       when kind in [:name, :int] do
    with {:ok, race2} <- resolve(&Resolver.resolve_race2/1, value), do: {:ok, {family, race2}}
  end

  defp resolve_param(%{family: family, param: :item_group}, {:name, const}) do
    with {:ok, group} <- resolve(&Resolver.resolve_item_group/1, const),
         do: {:ok, {family, group}}
  end

  # The `bAddItemHealRate` param is a bare item id kept verbatim - it is not
  # validated against the item catalog, which is not loaded during the import
  # mix task and which the runtime never needs to consult for this destination.
  defp resolve_param(%{family: family, param: :item}, {:int, id}) when id > 0,
    do: {:ok, {family, id}}

  # The `bAddDamageClass` param is a bare monster (mob database) id kept
  # verbatim, in the same spirit as the item-id param: it names a specific
  # monster the bonus applies against and is not validated against the mob
  # catalog at transpile time.
  defp resolve_param(%{family: family, param: :monster}, {:int, id}) when id > 0,
    do: {:ok, {family, id}}

  defp resolve_param(_schema, param_ast), do: unsupported({:unresolved_param, param_ast})

  @spec race_dest(atom(), atom() | {:class, :boss}) ::
          {:ok, dest()} | {:error, {:unsupported, detail()}}
  defp race_dest(family, {:class, :boss}) when family in [:addrace, :subrace],
    do: {:ok, {class_family(family), :boss}}

  defp race_dest(_family, {:class, :boss} = sentinel),
    do: unsupported({:unresolved_param, sentinel})

  defp race_dest(family, race), do: {:ok, {family, race}}

  @spec class_family(:addrace | :subrace) :: :addclass | :subclass
  defp class_family(:addrace), do: :addclass
  defp class_family(:subrace), do: :subclass

  @spec resolve((term() -> {:ok, term()} | Resolver.error()), term()) ::
          {:ok, term()} | {:error, {:unsupported, detail()}}
  defp resolve(resolver_fun, symbol) do
    case resolver_fun.(symbol) do
      {:ok, value} -> {:ok, value}
      {:error, {:unknown_symbol, s}} -> unsupported({:unresolved_param, s})
    end
  end

  @spec compile_expr(term(), %{String.t() => EquipScript.expr()}) ::
          {:ok, EquipScript.expr()} | {:error, {:unsupported, detail()}}
  defp compile_expr({:int, n}, _env), do: {:ok, n}
  defp compile_expr({:neg, {:int, n}}, _env), do: {:ok, -n}

  defp compile_expr({:neg, ast}, env) do
    with {:ok, expr} <- compile_expr(ast, env), do: {:ok, {:-, 0, expr}}
  end

  defp compile_expr({:call, "getrefine", []}, _env), do: {:ok, :refine}

  # `eaclass()` and the `&` masks scripts test it with (`eaclass()&EAJL_THIRD`).
  defp compile_expr({:call, "eaclass", []}, _env), do: {:ok, :job_mapid}
  defp compile_expr({:bin, :&, lhs, rhs}, env), do: compile_math(:band, lhs, rhs, env)

  defp compile_expr({:call, "gettime", [selector]}, env) do
    with {:ok, selector} <- compile_expr(selector, env), do: {:ok, {:gettime, selector}}
  end

  defp compile_expr({:name, "BaseLevel"}, _env), do: {:ok, :base_level}
  defp compile_expr({:name, "JobLevel"}, _env), do: {:ok, :job_level}
  defp compile_expr({:name, "Hp"}, _env), do: {:ok, :current_hp}

  defp compile_expr({:name, "PET_INTIMATE_" <> _level = symbol}, _env),
    do: resolve(&Resolver.resolve_pet_intimate/1, symbol)

  defp compile_expr({:name, symbol} = ast, _env) do
    with {:ok, source} <- NpcResolver.constant(String.upcase(symbol)),
         {value, ""} <- Integer.parse(source) do
      {:ok, value}
    else
      _ -> unsupported({:expression, ast})
    end
  end

  defp compile_expr({:ternary, cond_ast, then_ast, else_ast}, env) do
    with {:ok, condition} <- compile_cond(cond_ast, env),
         {:ok, then_expr} <- compile_expr(then_ast, env),
         {:ok, else_expr} <- compile_expr(else_ast, env) do
      {:ok, {:ternary, condition, then_expr, else_expr}}
    end
  end

  defp compile_expr({:var, :local, name, :int}, env) do
    case Map.fetch(env, name) do
      {:ok, expr} -> {:ok, expr}
      :error -> unsupported({:unassigned_var, name})
    end
  end

  defp compile_expr({:bin, op, lhs, rhs}, env) when op in @arith_ops do
    with {:ok, l} <- compile_expr(lhs, env),
         {:ok, r} <- compile_expr(rhs, env) do
      {:ok, {arith_op(op), l, r}}
    end
  end

  # A comparison used where an integer is expected is rAthena's C idiom of a
  # boolean-as-int (`2+3*(getrefine()>5)`): it compiles to a `{:bool, cond}`
  # expression evaluating to 1/0.
  defp compile_expr({:bin, op, _lhs, _rhs} = ast, env) when op in @compare_ops do
    with {:ok, condition} <- compile_cond(ast, env), do: {:ok, {:bool, condition}}
  end

  defp compile_expr({:call, "getmapflag", [map_ast, {:name, symbol}]}, env)
       when is_map_key(@map_flags, symbol) do
    with {:ok, map} <- compile_string_expr(map_ast, env),
         do: {:ok, {:map_flag, map, Map.fetch!(@map_flags, symbol)}}
  end

  defp compile_expr({:call, "getequipid", [slot]}, env),
    do: compile_equipment_read(:id, slot, env)

  defp compile_expr({:call, "getequiprefinerycnt", [slot]}, env),
    do: compile_equipment_read(:refine, slot, env)

  defp compile_expr({:call, "getiteminfo", [{:call, name, [slot]}, selector]} = ast, env) do
    if String.downcase(name) == "getequipid" and item_view_selector?(selector) do
      compile_equipment_read(:view, slot, env)
    else
      unsupported({:expression, ast})
    end
  end

  # `getskilllv(<skill>)` reads the wearer's learned level of a skill; the id
  # resolves like a `bonus2` skill param and the runtime supplies the level from
  # its learned-skills input.
  defp compile_expr({:call, "getskilllv", [skill_ast]}, _env) do
    with {:ok, id} <- resolve_skill_ref(skill_ast), do: {:ok, {:skill_lv, id}}
  end

  # `readparam(<stat>)` reads the wearer's base stat; only the base/trait stat
  # constants (`bStr`, `bPow`, ...) are supported, resolving to the stat atom
  # the runtime feeds from its `:stats` input. Any other parameter is
  # unsupported.
  defp compile_expr({:call, "readparam", [{:name, const}]}, _env) do
    with {:ok, stat} <- resolve(&Resolver.resolve_stat_param/1, const), do: {:ok, {:stat, stat}}
  end

  # `getrandomoptinfo(<type>)` reads a field of the random option whose script
  # is running; an attribute type other than ROA_ID/ROA_VALUE/ROA_PARAM reads 0.
  defp compile_expr({:call, "getrandomoptinfo", [type_ast]}, _env) do
    case type_ast do
      {:name, "ROA_ID"} -> {:ok, {:random_option, :id}}
      {:name, "ROA_VALUE"} -> {:ok, {:random_option, :value}}
      {:name, "ROA_PARAM"} -> {:ok, {:random_option, :param}}
      {:int, 0} -> {:ok, {:random_option, :id}}
      {:int, 1} -> {:ok, {:random_option, :value}}
      {:int, 2} -> {:ok, {:random_option, :param}}
      {:int, _other} -> {:ok, 0}
      other -> unsupported({:unresolved_param, other})
    end
  end

  # `getpetinfo(<PETINFO_*>)` reads the owner's pet; the name is a string and
  # has no place in an integer expression.
  defp compile_expr({:call, "getpetinfo", [{:name, symbol}]} = ast, _env) do
    case resolve(&Resolver.resolve_pet_info/1, symbol) do
      {:ok, :name} -> unsupported({:expression, ast})
      {:ok, field} -> {:ok, {:pet_info, field}}
      error -> error
    end
  end

  defp compile_expr({:call, "getpetinfo", [type_ast]}, _env),
    do: unsupported({:unresolved_param, type_ast})

  # `pow`, `min` and `max` are pure two-argument integer combinators over the
  # input-pure vocabulary; they compile to the matching binary-op IR node.
  defp compile_expr({:call, "pow", [lhs, rhs]}, env), do: compile_math(:pow, lhs, rhs, env)
  defp compile_expr({:call, "min", [lhs, rhs]}, env), do: compile_math(:min, lhs, rhs, env)
  defp compile_expr({:call, "max", [lhs, rhs]}, env), do: compile_math(:max, lhs, rhs, env)

  defp compile_expr({:call, name, args}, env) do
    normalized_name = String.downcase(name)

    if normalized_name == name do
      unsupported({:unsupported_call, name})
    else
      compile_expr({:call, normalized_name, args}, env)
    end
  end

  defp compile_expr(other, _env), do: unsupported({:expression, other})

  defp item_view_selector?({:int, 11}), do: true
  defp item_view_selector?({:name, name}), do: String.upcase(name) == "ITEMINFO_VIEW"
  defp item_view_selector?(_selector), do: false

  defp compile_equipment_read(field, {:name, name} = slot, env) do
    case NpcResolver.equip_slot(String.upcase(name)) do
      {:ok, index} -> {:ok, {:equip_item, field, index}}
      :error -> compile_equipment_read_expr(field, slot, env)
    end
  end

  defp compile_equipment_read(field, slot, env),
    do: compile_equipment_read_expr(field, slot, env)

  defp compile_equipment_read_expr(field, slot, env) do
    with {:ok, expr} <- compile_expr(slot, env), do: {:ok, {:equip_item, field, expr}}
  end

  @spec compile_math(:min | :max | :pow | :band, term(), term(), %{
          String.t() => EquipScript.expr()
        }) ::
          {:ok, EquipScript.expr()} | {:error, {:unsupported, detail()}}
  defp compile_math(op, lhs, rhs, env) do
    with {:ok, l} <- compile_expr(lhs, env),
         {:ok, r} <- compile_expr(rhs, env) do
      {:ok, {op, l, r}}
    end
  end

  @spec compile_cond(term(), %{String.t() => EquipScript.expr()}) ::
          {:ok, EquipScript.condition()} | {:error, {:unsupported, detail()}}
  defp compile_cond({:call, "isequipped", args}, _env) when args != [] do
    with {:ok, ids} <- resolve_item_refs(args), do: {:ok, {:equipped, ids}}
  end

  defp compile_cond({:not, condition}, env) do
    with {:ok, condition} <- compile_cond(condition, env), do: {:ok, {:not, condition}}
  end

  # An equality/inequality between a job reader (`Class`/`BaseClass`/`BaseJob`)
  # and a `Job_*` constant compiles to a `{:job_cmp, ...}` condition resolved
  # through `JobLineage` at runtime; anything else is an ordinary numeric compare.
  defp compile_cond({:bin, op, lhs, rhs}, env) when op in [:==, :!=] do
    case job_operands(lhs, rhs) do
      {:ok, reader, class_sym} ->
        with {:ok, job} <- resolve(&Resolver.resolve_class/1, class_sym),
             do: {:ok, {:job_cmp, op, reader, job}}

      :not_job ->
        compile_equality_cond(op, lhs, rhs, env)
    end
  end

  defp compile_cond({:bin, op, lhs, rhs}, env) when op in @compare_ops do
    compile_binary_cond(op, lhs, rhs, env)
  end

  defp compile_cond({:bin, op, lhs, rhs}, env) when op in @logic_ops do
    with {:ok, l} <- compile_cond(lhs, env),
         {:ok, r} <- compile_cond(rhs, env) do
      {:ok, {logic_op(op), l, r}}
    end
  end

  defp compile_cond(other, env) do
    case compile_expr(other, env) do
      {:ok, expr} -> {:ok, {:!=, expr, 0}}
      {:error, _reason} -> unsupported({:condition, other})
    end
  end

  defp compile_equality_cond(op, lhs, rhs, env) do
    if string_shaped?(lhs) or string_shaped?(rhs) do
      with {:ok, left} <- compile_string_expr(lhs, env),
           {:ok, right} <- compile_string_expr(rhs, env) do
        {:ok, {:string_cmp, op, left, right}}
      end
    else
      compile_binary_cond(op, lhs, rhs, env)
    end
  end

  defp compile_string_expr({:str, value}, _env), do: {:ok, value}

  defp compile_string_expr({:call, "getpetinfo", [{:name, "PETINFO_NAME"}]}, _env),
    do: {:ok, {:pet_info, :name}}

  defp compile_string_expr({:call, name, [selector]}, env) do
    if String.downcase(name) == "strcharinfo" do
      with {:ok, selector} <- compile_expr(selector, env), do: {:ok, {:char_info, selector}}
    else
      unsupported({:string_expression, {:call, name, [selector]}})
    end
  end

  defp compile_string_expr(ast, _env), do: unsupported({:string_expression, ast})

  defp string_shaped?({:str, _value}), do: true
  defp string_shaped?({:var, _scope, _name, :str}), do: true

  defp string_shaped?({:call, "getpetinfo", [{:name, "PETINFO_NAME"}]}), do: true

  defp string_shaped?({:call, name, _args}),
    do: String.downcase(name) == "strcharinfo"

  defp string_shaped?({:ternary, _condition, then_ast, else_ast}),
    do: string_shaped?(then_ast) or string_shaped?(else_ast)

  defp string_shaped?({:bin, op, lhs, rhs}) when op in @arith_ops,
    do: string_shaped?(lhs) or string_shaped?(rhs)

  defp string_shaped?(_ast), do: false

  @spec compile_binary_cond(atom(), term(), term(), %{String.t() => EquipScript.expr()}) ::
          {:ok, EquipScript.condition()} | {:error, {:unsupported, detail()}}
  defp compile_binary_cond(op, lhs, rhs, env) do
    with {:ok, l} <- compile_expr(lhs, env),
         {:ok, r} <- compile_expr(rhs, env) do
      {:ok, {op, l, r}}
    end
  end

  defp resolve_item_refs(args) do
    Enum.reduce_while(args, {:ok, []}, fn arg, {:ok, ids} ->
      case resolve_item_ref(arg) do
        {:ok, id} -> {:cont, {:ok, [id | ids]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, ids} -> {:ok, Enum.reverse(ids)}
      {:error, _} = error -> error
    end
  end

  defp resolve_item_ref({:int, id}), do: resolve(&Resolver.resolve_item/1, id)
  defp resolve_item_ref({:name, symbol}), do: resolve(&Resolver.resolve_item/1, symbol)
  defp resolve_item_ref({:str, symbol}), do: resolve(&Resolver.resolve_item/1, symbol)
  defp resolve_item_ref(other), do: unsupported({:unresolved_param, other})

  # Classifies an `==`/`!=` operand pair as a job comparison when one side is a
  # job reader name and the other a `Job_*` constant (either order); otherwise
  # the pair is an ordinary numeric comparison.
  @spec job_operands(term(), term()) :: {:ok, atom(), String.t()} | :not_job
  defp job_operands({:name, a}, {:name, b}) do
    case {job_reader(a), job_reader(b)} do
      {reader, nil} when not is_nil(reader) -> job_pair(reader, b)
      {nil, reader} when not is_nil(reader) -> job_pair(reader, a)
      _ -> :not_job
    end
  end

  defp job_operands(_lhs, _rhs), do: :not_job

  defp job_pair(reader, const) do
    if job_const?(const), do: {:ok, reader, const}, else: :not_job
  end

  @spec job_reader(String.t()) :: atom() | nil
  defp job_reader(name) do
    case String.downcase(name) do
      "class" -> :class
      "baseclass" -> :base_class
      "basejob" -> :base_job
      _ -> nil
    end
  end

  @spec job_const?(String.t()) :: boolean()
  defp job_const?(name), do: String.match?(name, ~r/^job_/i)

  @spec arith_op(atom()) :: EquipScript.arith_op()
  defp arith_op(:/), do: :div
  defp arith_op(op), do: op

  @spec logic_op(atom()) :: EquipScript.logic_op()
  defp logic_op(:&&), do: :and
  defp logic_op(:||), do: :or

  @spec unsupported(detail()) :: {:error, {:unsupported, detail()}}
  defp unsupported(detail), do: {:error, {:unsupported, detail}}
end
