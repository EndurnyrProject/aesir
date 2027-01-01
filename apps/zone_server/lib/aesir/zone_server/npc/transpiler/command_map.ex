defmodule Aesir.ZoneServer.Npc.Transpiler.CommandMap do
  @moduledoc """
  Data-driven registry of rAthena NPC buildins the transpiler maps onto the
  Aesir script DSL.

  The single extension point of the NPC codegen: implementing a new buildin is
  a DSL op plus a data edit here. Anything absent emits a raising stub —
  `todo(ctx, name, args)` in statement position, `Todo.call!(name, args)` in
  expression position.

  Dialog primitives (`mes`, `next`, `close`, `close2`, `close3`, `end`,
  `select`, `prompt`, `input`, `menu`) and the subroutine machinery
  (`callfunc`, `callsub`, `getarg`, `rand`, `getnpctimer`) are shaped directly
  by `Codegen`, not listed here.

  Buildin lookups (`command/1`, `call_read/1`, `supported?/1`) are
  case-insensitive, matching rAthena's script engine — the corpus spells
  `Initnpctimer`, `Monster` and friends freely.

  ## Command rules

  - `%{dsl: name, args: types}` — positional DSL call `name(ctx, a0, …)`;
    each type (`:int`, `:string`, `:item`, `:status`, `:emote`, `:effect`,
    `:equip_slot`, `:skill`) tells the codegen how to render/resolve the argument. A call
    with more arguments than declared types is truncated to the declared arity
    (trailing/optional buildin args, e.g. `setnpcdisplay`'s size, are dropped).
    An explicit `arity` range instead keeps unsupported forms as stubs.
  - `%{shape: :nullary, dsl: name}` — a no-argument effect (`nude`) → `name(ctx)`;
    any trailing rAthena arg (e.g. the optional char id) is dropped.
  - `%{shape: :heal, dsl: name}` — `heal <hp>,<sp>` → `name(ctx, hp: _, sp: _)`.
  - `%{shape: :warp}` — `warp "map",x,y`: a literal `"Random"`/`"SavePoint"`
    target folds to the one-argument DSL form, any other map expression
    (literal or runtime) passes through to `warp/4`; other arities stay a stub.
  - `%{shape: :ref1, dsl: name}` — a single-argument buildin (an event ref or
    an NPC name) → `name(ctx, arg)`; any other arg count stays a stub.
  - `%{shape: :npctalk, dsl: name}` — `npctalk "<msg>"{,"<npc>"{,<flag>{,<color>}}}`:
    the bare form → `name(ctx, msg)`, the optional tail → a keyword call
    (`name(ctx, msg, npc: _, target: _)`). An empty-string NPC name means the
    attached NPC and is dropped; the `<color>` argument is hoisted (for side
    effects) then dropped, as the chat wire message carries no color.
  - `%{shape: :soundeffectall, dsl: name}` — `soundeffectall "<file>",<type>
    {,"<map>"{,<x0>,<y0>,<x1>,<y1>}}` → `name(ctx, file, type)`,
    `name(ctx, file, type, map)` or `name(ctx, file, type, map, {x0, y0, x1, y1})`;
    a map with an incomplete rectangle stays a stub.
  - `%{shape: :timer, dsl: name}` — `initnpctimer`/`stopnpctimer`/`startnpctimer`:
    zero args (self) → `name(ctx)`, one arg (a name, or the attach/detach flag
    the DSL tells apart at runtime) → `name(ctx, arg)`, a name and a flag →
    `name(ctx, name, flag)`; any longer form stays a stub.
  - `%{shape: :timer_tick, dsl: name}` — `setnpctimer <tick>{,"<npc name>"}`:
    `name(ctx, tick)` or `name(ctx, tick, npc)`; any other arity stays a stub.
  - `%{shape: :opt1, dsl: name}` — an effect with one optional argument
    (`setcart {<type>}`, `enablenpc {"name"}`): zero args → `name(ctx)` (the
    DSL default/self form), one arg → `name(ctx, arg)`; any longer form stays
    a stub.
  - `%{shape: :item_group_optional, dsl: name, args: types, defaults: pads}` —
    an item-group command/read with trailing optional arguments; missing
    arguments emit `pads` (the reference's subgroup default is 1).
  - `%{shape: :riding, dsl: name}` — `setriding {<n>}` (rAthena mount/dismount):
    zero args → `name(ctx, true)`; one arg → `name(ctx, <n> != 0)` (a literal
    `0` dismounts, anything else mounts, matching rAthena); any longer form
    stays a stub.
  - `%{shape: :returning, dsl: name, args: types}` — a buildin that changes the
    player and returns a value (`setrandomoption`): the DSL returns
    `{ctx, value}`, so a statement binds `{ctx, _} =` and an expression hoists
    `{ctx, tmp} =`.
  - `%{shape: :item_attrs, dsl: name, arrays: bool, args: types}` — an
    item buildin with explicit attributes (`getitem2/3`, `getitembound2/3`,
    `rentitem`, `rentitem2/3`, `delitem/2/3`, and `countitem3` as a read): the fixed arguments by type, then with `arrays` the three
    parallel option arrays read into the ordered option slots of
    `random_options/3`, then the optional account target as given; a call
    missing a fixed argument stays a stub.
  - `%{shape: :monster}` — `monster "map",x,y,"name",id,amount{,"event"...}`
    → `summon_mob(ctx, mob_id: _, map: _, at: _, ...)`; the display name
    becomes `name:` (omitted for `"--en--"`) and the size/ai tail is dropped.
  - `%{shape: :areamonster}` — `areamonster "map",x1,y1,x2,y2,"name",id,
    amount{,"event"...}` → `summon_mob_area(ctx, mob_id: _, map: _, area: _,
    ...)`; the display name and the size/ai tail map like `monster`.
  - `%{shape: :getmapxy, dsl: name}` — `getmapxy(<map$>,<x>,<y>{,<type>})`
    writes its three output variables from the position of the attached player
    (`BL_PC`, the reference default) or of the running NPC (`BL_NPC`); see
    "Output-variable buildins" below.
  - `%{shape: :getpartymember, dsl: name}` — `getpartymember(<party id>{,<type>{,<array>}})`
    writes the members into the `$@partymember*` array or the named one and
    returns the member count; see "Output-variable buildins" below.
  - `%{shape: :questinfo, dsl: name}` — `questinfo <Icon>{,<Mark Color>{,"<cond>"}}`
    (OnInit-only): the `QTYPE_*`/`QMARK_*` constants resolve to their client
    ints and a string-literal condition transpiles into a `(ctx -> boolean)`
    predicate closure; a dynamic condition, unknown constant, or unexpected
    arity stays a stub.
  - `%{shape: :announce, dsl: name, fixed: n}` — the broadcast buildins
    (`announce`/`mapannounce`/`areaannounce`/`broadcast`, plus `dispbottom`,
    the self-scoped chat-box message): keep the `n` fixed prefix args plus an
    optional trailing color; the rAthena font tail
    (fontType/fontSize/fontAlign/fontY) has no DSL equivalent and is dropped.
  - `%{shape: :setnpcdisplay}` — `setnpcdisplay`'s four arities, disambiguated
    by argument count and the second argument's type: `("<npc>", <sprite>)` is
    sprite-only, `("<npc>", "<display>")` name-only, the 3-arg form name +
    sprite, the 4-arg form adds size. A sprite name constant (`4_M_THIEF_RUMIN`)
    resolves via the `e_job_types` sprite table; an unknown constant or any
    other shape stays a stub.
  - `%{shape: :navigateto, dsl: name}` — `navigateto "<map>"{,<x>,<y>,<flag>,
    <hide_window>,<monster_id>}`: the map is required; the trailing args default
    to (0,0), `NAV_KAFRA_AND_AIRSHIP`, hidden, and no monster, matching rAthena.
    A `NAV_*` flag constant resolves to its service int, `hide_window` folds any
    nonzero to a boolean, and the optional `<char_id>` tail (target another
    character) is dropped.

  ## Output-variable buildins

  Two shapes write variables in place rather than through a `set`:

  - `:getmapxy` requires its first three arguments to be plain variable
    references (`getmapxy` refuses anything else in the reference) and its
    optional type to be the `BL_PC`/`BL_NPC` constant or its ordinal; the
    emitted code binds the read tuple and writes the three references in the
    reference's order, so upstream's `getmapxy(.@m$,.@x,.@x,BL_NPC)` really
    does overwrite x with y. A fifth argument is accepted for `BL_NPC` only
    (the NPC's unique name or gid); an NPC that does not resolve leaves the
    three references untouched, as the reference does. A named `BL_PC` form
    stays a stub.
  - `:getpartymember` takes a literal type: `1` character ids, `2` account ids,
    any other value names. The optional array is passed to the DSL by its
    script name. A type above `2` into a number array stays a stub.

  ## Reads

  `@reads` maps bare parameter names (`BaseLevel`, `Zeny`, …) to DSL read
  functions; `@call_reads` maps call-style reads (`countitem(id)`) the same
  way, plus one dedicated shape:

  - `%{shape: :nullary, dsl: name}` — a read with no supported arguments
    (`checkfalcon()`); any argument stays a stub.
  - `%{shape: :opt_read, dsl: name}` — a read with one optional integer
    argument (`is_party_leader({<party id>})`): zero args → `name(ctx)`, one
    arg → `name(ctx, arg)`; any longer form stays a stub.
  - `%{shape: :strcharinfo, dsl: name}` — `strcharinfo(type{,<char id>})`:
    exactly one integer selector and one optional integer character id; every
    other arity stays a stub.
  - `%{shape: :quest_check, dsl: name}` — `checkquest(id)` /
    `checkquest(id, HUNTING)` (and `questprogress`, the same core aliased):
    the default args-truncation rule (above) would silently drop the
    optional mode argument, so this shape keeps both the 1- and 2-arg forms.
    The mode constant (`HAVEQUEST`/`PLAYTIME`/`HUNTING`) resolves via the
    `:quest_mode` typed arg to `:havequest`/`:playtime`/`:hunting`.

  `@params` lists every rAthena character parameter (`export_parameter` in
  `src/map/script_constants.hpp`). A parameter without a `@reads` entry is
  unsupported: reading or writing it stubs instead of falling through to a
  character variable, which would silently read `0`.
  """

  @type rule :: map()

  @commands %{
    "getitem" => %{dsl: "give_item", args: [:item, :int]},
    "getgroupitem" => %{dsl: "get_group_item", args: [:item_group]},
    "getrandgroupitem" => %{
      shape: :item_group_optional,
      dsl: "get_rand_group_item",
      args: [:item_group, :int, :int, :int, :int],
      defaults: ["0", "1", "0", "0"]
    },
    "getnameditem" => %{dsl: "get_named_item", args: [:item, :string]},
    "rentitem" => %{
      shape: :item_attrs,
      dsl: "give_item_rental",
      arrays: false,
      args: [:item, :int]
    },
    "rentitem2" => %{
      shape: :item_attrs,
      dsl: "rentitem2",
      arrays: false,
      args: [:item, :int, :int, :int, :int, :item, :item, :item, :item]
    },
    "rentitem3" => %{
      shape: :item_attrs,
      dsl: "rentitem3",
      arrays: true,
      args: [:item, :int, :int, :int, :int, :item, :item, :item, :item]
    },
    "getitem3" => %{
      shape: :item_attrs,
      dsl: "getitem3",
      arrays: true,
      args: [:item, :int, :int, :int, :int, :item, :item, :item, :item]
    },
    "getitembound2" => %{
      shape: :item_attrs,
      dsl: "getitembound2",
      arrays: false,
      args: [:item, :int, :int, :int, :int, :item, :item, :item, :item, :bound]
    },
    "getitembound3" => %{
      shape: :item_attrs,
      dsl: "getitembound3",
      arrays: true,
      args: [:item, :int, :int, :int, :int, :item, :item, :item, :item, :bound]
    },
    "setrandomoption" => %{
      shape: :returning,
      dsl: "setrandomoption",
      args: [:equip_slot, :int, :int, :int, :int]
    },
    "randomoptgroup" => %{dsl: "randomoptgroup", args: [:int]},
    "addmonsterdrop" => %{shape: :returning, dsl: "addmonsterdrop", args: [:int, :item, :int]},
    "unitwarp" => %{shape: :returning, dsl: "unitwarp", args: [:int, :string, :int, :int]},
    "delmonsterdrop" => %{shape: :returning, dsl: "delmonsterdrop", args: [:int, :item]},
    "getitembound" => %{dsl: "give_item_bound", args: [:item, :int, :bound]},
    "getitem2" => %{
      shape: :item_attrs,
      dsl: "getitem2",
      arrays: false,
      args: [:item, :int, :int, :int, :int, :item, :item, :item, :item]
    },
    "delitem" => %{shape: :item_attrs, dsl: "delitem", arrays: false, args: [:item, :int]},
    "makeitem" => %{
      shape: :item_attrs,
      dsl: "makeitem",
      arrays: false,
      args: [:item, :int, :string, :int, :int]
    },
    "makeitem2" => %{
      shape: :item_attrs,
      dsl: "makeitem2",
      arrays: false,
      args: [:item, :int, :string, :int, :int, :int, :int, :int, :item, :item, :item, :item]
    },
    "makeitem3" => %{
      shape: :item_attrs,
      dsl: "makeitem3",
      arrays: true,
      args: [:item, :int, :string, :int, :int, :int, :int, :int, :item, :item, :item, :item]
    },
    "delitem2" => %{
      shape: :item_attrs,
      dsl: "delitem2",
      arrays: false,
      args: [:item, :int, :int, :int, :int, :item, :item, :item, :item]
    },
    "delitem3" => %{
      shape: :item_attrs,
      dsl: "delitem3",
      arrays: true,
      args: [:item, :int, :int, :int, :int, :item, :item, :item, :item]
    },
    "delequip" => %{dsl: "delequip", args: [:equip_slot]},
    "successrefitem" => %{dsl: "successrefitem", args: [:equip_slot, :int]},
    "failedrefitem" => %{dsl: "failedrefitem", args: [:equip_slot]},
    "disable_items" => %{shape: :nullary, dsl: "disable_items"},
    "disableitemuse" => %{shape: :nullary, dsl: "disable_items"},
    "enable_items" => %{shape: :nullary, dsl: "enable_items"},
    "enableitemuse" => %{shape: :nullary, dsl: "enable_items"},
    "getexp" => %{dsl: "getexp", args: [:int, :int]},
    "resetlvl" => %{dsl: "resetlvl", args: [:int]},
    "resetskill" => %{shape: :nullary, dsl: "reset_skills"},
    "heal" => %{shape: :heal, dsl: "heal"},
    "itemheal" => %{shape: :heal, dsl: "item_heal"},
    "percentheal" => %{shape: :heal, dsl: "percent_heal"},
    "sc_start" => %{dsl: "sc_start", args: [:status, :int, :int]},
    "sc_end" => %{dsl: "sc_end", args: [:status]},
    "emotion" => %{dsl: "emotion", args: [:emote, :int]},
    "specialeffect" => %{shape: :specialeffect, dsl: "specialeffect"},
    "specialeffect2" => %{dsl: "specialeffect2", args: [:effect]},
    "cutin" => %{dsl: "cutin", args: [:string, :int]},
    "readbook" => %{dsl: "readbook", args: [:int, :int]},
    "soundeffect" => %{dsl: "soundeffect", args: [:string, :int]},
    "soundeffectall" => %{shape: :soundeffectall, dsl: "soundeffectall"},
    "progressbar" => %{dsl: "progressbar", args: [:string, :int]},
    "navigateto" => %{shape: :navigateto, dsl: "navigateto"},
    "getmapxy" => %{shape: :getmapxy, dsl: "getmapxy"},
    "getpartymember" => %{shape: :getpartymember, dsl: "getpartymember"},
    "consumeitem" => %{dsl: "consumeitem", args: [:item]},
    "nude" => %{shape: :nullary, dsl: "nude"},
    "viewpoint" => %{dsl: "viewpoint", args: [:int, :int, :int, :int, :int]},
    "killmonster" => %{dsl: "killmonster", args: [:string, :string]},
    "killmonsterall" => %{dsl: "killmonsterall", args: [:string]},
    "sleep" => %{dsl: "sleep", args: [:int]},
    "sleep2" => %{dsl: "sleep2", args: [:int]},
    "warp" => %{shape: :warp},
    "mapwarp" => %{
      dsl: "mapwarp",
      args: [:string, :string, :int, :int, :int, :int]
    },
    "warpchar" => %{dsl: "warpchar", args: [:string, :int, :int, :int]},
    "areawarp" => %{
      dsl: "areawarp",
      args: [:string, :int, :int, :int, :int, :string, :int, :int, :int, :int]
    },
    "savepoint" => %{shape: :savepoint},
    "jobchange" => %{dsl: "jobchange", args: [:job]},
    "itemskill" => %{dsl: "itemskill", args: [:skill_opts]},
    "donpcevent" => %{shape: :ref1, dsl: "donpcevent"},
    "doevent" => %{shape: :ref1, dsl: "doevent"},
    "movenpc" => %{dsl: "movenpc", args: [:string, :int, :int, :int], arity: 3..4},
    "npctalk" => %{shape: :npctalk, dsl: "npctalk"},
    "enablenpc" => %{shape: :opt1, dsl: "enablenpc"},
    "disablenpc" => %{shape: :opt1, dsl: "disablenpc"},
    "hideonnpc" => %{shape: :opt1, dsl: "hideonnpc"},
    "hideoffnpc" => %{shape: :opt1, dsl: "hideoffnpc"},
    "cloakonnpc" => %{shape: :opt1, dsl: "cloakonnpc"},
    "cloakonnpcself" => %{shape: :opt1, dsl: "cloakonnpc"},
    "cloakoffnpcself" => %{shape: :opt1, dsl: "cloakoffnpcself"},
    "initnpctimer" => %{shape: :timer, dsl: "initnpctimer"},
    "stopnpctimer" => %{shape: :timer, dsl: "stopnpctimer"},
    "startnpctimer" => %{shape: :timer, dsl: "startnpctimer"},
    "setnpctimer" => %{shape: :timer_tick, dsl: "setnpctimer"},
    "monster" => %{shape: :monster},
    "areamonster" => %{shape: :areamonster},
    "announce" => %{shape: :announce, dsl: "announce", fixed: 2},
    "broadcast" => %{shape: :announce, dsl: "broadcast", fixed: 2},
    "mapannounce" => %{shape: :announce, dsl: "mapannounce", fixed: 3},
    "areaannounce" => %{shape: :announce, dsl: "areaannounce", fixed: 7},
    "dispbottom" => %{shape: :announce, dsl: "dispbottom", fixed: 1},
    "logmes" => %{dsl: "logmes", args: [:string]},
    "setcart" => %{shape: :opt1, dsl: "setcart"},
    "setfalcon" => %{shape: :riding, dsl: "setfalcon"},
    "setriding" => %{shape: :riding, dsl: "set_riding"},
    "openstorage" => %{shape: :nullary, dsl: "openstorage"},
    "guildopenstorage" => %{shape: :nullary, dsl: "guildopenstorage"},
    "setquest" => %{dsl: "setquest", args: [:int]},
    "erasequest" => %{dsl: "erasequest", args: [:int]},
    "completequest" => %{dsl: "completequest", args: [:int]},
    "changequest" => %{dsl: "changequest", args: [:int, :int]},
    "questinfo" => %{shape: :questinfo, dsl: "questinfo"},
    "repair" => %{dsl: "repair", args: [:int]},
    "repairall" => %{shape: :nullary, dsl: "repairall"},
    "skill" => %{dsl: "skill", args: [:skill, :int, :int]},
    "npcskill" => %{dsl: "npcskill", args: [:skill, :int, :int, :int]},
    "skilleffect" => %{dsl: "skilleffect", args: [:skill, :int]},
    "setlook" => %{dsl: "setlook", args: [:look, :int]},
    "setcell" => %{dsl: "setcell", args: [:string, :int, :int, :int, :int, :cell_type, :int]},
    "setpcblock" => %{dsl: "setpcblock", args: [:int, :int, :int]},
    "setnpcdisplay" => %{shape: :setnpcdisplay},
    "waitingroom" => %{dsl: "waitingroom", args: [:string, :int, :string, :int, :int, :int, :int]},
    "delwaitingroom" => %{shape: :opt1, dsl: "delwaitingroom"},
    "enablewaitingroomevent" => %{shape: :opt1, dsl: "enablewaitingroomevent"},
    "disablewaitingroomevent" => %{shape: :opt1, dsl: "disablewaitingroomevent"},
    "warpwaitingpc" => %{shape: :warp_waitingpc, dsl: "warpwaitingpc"},
    "waitingroomkick" => %{dsl: "waitingroomkick", args: [:string, :string]},
    "kickwaitingroomall" => %{shape: :opt1, dsl: "kickwaitingroomall"},
    "getwaitingroomusers" => %{shape: :opt1, dsl: "getwaitingroomusers"}
  }

  # Global rAthena functions (`callfunc "Name"`) mapped onto DSL primitives.
  # `:command` emits `dsl(ctx, args…)` in statement position through the same
  # typed-argument path as `@commands`, so it must declare `args:`; `:read`
  # emits `dsl(ctx)` in expression position.
  @functions %{
    "Job_Change" => %{kind: :command, dsl: "jobchange", args: [:job]},
    "F_CanChangeJob" => %{kind: :read, dsl: "can_change_job?"},
    "F_GetNumSuffix" => %{kind: :read, dsl: "num_suffix"},
    "F_InsertComma" => %{kind: :read, dsl: "insert_comma"},
    "F_getpositionname" => %{kind: :read, dsl: "equip_position_name"}
  }

  @warp_targets %{
    "Random" => ":random",
    "SavePoint" => ":save_point"
  }

  @reads %{
    "BaseClass" => "base_class",
    "BaseJob" => "base_job",
    "BaseLevel" => "base_level",
    "JobLevel" => "job_level",
    "Upper" => "upper",
    "SkillPoint" => "skill_point",
    "Class" => "class",
    "Sex" => "sex",
    "Hp" => "hp",
    "MaxHp" => "max_hp",
    "Sp" => "sp",
    "MaxSp" => "max_sp",
    "Weight" => "weight",
    "MaxWeight" => "max_weight",
    "Zeny" => "zeny"
  }

  @params ~w(Ap BankVault BaseClass BaseExp BaseJob BaseLevel CharMoves CharRename Class Font
             Hp JobExp JobLevel Karma killedgid killedrid killerrid Manner MaxAp MaxHp MaxSp
             MaxWeight NextBaseExp NextJobExp Sex Sitting SkillPoint Sp StatusPoint TraitPoint
             Upper Weight Zeny)

  @call_reads %{
    "countitem" => %{dsl: "count_item", args: [:item]},
    "countitem2" => %{
      dsl: "countitem2",
      args: [:item, :int, :int, :int, :item, :item, :item, :item]
    },
    "countitem3" => %{
      shape: :item_attrs,
      dsl: "countitem3",
      arrays: true,
      args: [:item, :int, :int, :int, :item, :item, :item, :item]
    },
    "groupranditem" => %{
      shape: :item_group_optional,
      dsl: "group_rand_item",
      args: [:item_group, :int],
      defaults: ["1"]
    },
    "isequipped" => %{dsl: "is_equipped", args: [:item]},
    "getequipid" => %{dsl: "getequipid", args: [:equip_slot]},
    "getequipcardid" => %{dsl: "getequipcardid", args: [:equip_slot, :int]},
    "getequipisequiped" => %{dsl: "getequipisequiped", args: [:equip_slot]},
    "getequiprefinerycnt" => %{dsl: "getequiprefinerycnt", args: [:equip_slot]},
    "getequiprandomoption" => %{dsl: "getequiprandomoption", args: [:equip_slot, :int, :int]},
    "getrandomoptinfo" => %{dsl: "getrandomoptinfo", args: [:int]},
    "addmonsterdrop" => %{shape: :returning, dsl: "addmonsterdrop", args: [:int, :item, :int]},
    "unitwarp" => %{shape: :returning, dsl: "unitwarp", args: [:int, :string, :int, :int]},
    "delmonsterdrop" => %{shape: :returning, dsl: "delmonsterdrop", args: [:int, :item]},
    "setrandomoption" => %{
      shape: :returning,
      dsl: "setrandomoption",
      args: [:equip_slot, :int, :int, :int, :int]
    },
    "getequipname" => %{dsl: "getequipname", args: [:equip_slot]},
    "getequipweaponlv" => %{dsl: "getequipweaponlv", args: [:equip_slot]},
    "getequiparmorlv" => %{dsl: "getequiparmorlv", args: [:equip_slot]},
    "getequipisenableref" => %{dsl: "getequipisenableref", args: [:equip_slot]},
    "getequippercentrefinery" => %{dsl: "getequippercentrefinery", args: [:equip_slot, :int]},
    "getequiprefinecost" => %{dsl: "getequiprefinecost", args: [:equip_slot, :int, :int]},
    "getiteminfo" => %{dsl: "getiteminfo", args: [:item, :int]},
    "getmonsterinfo" => %{dsl: "getmonsterinfo", args: [:int, :int]},
    "strcharinfo" => %{shape: :strcharinfo, dsl: "char_name"},
    "jobname" => %{dsl: "job_name", args: [:int]},
    "isbegin_quest" => %{dsl: "isbegin_quest", args: [:int]},
    "is_party_leader" => %{shape: :opt_read, dsl: "party_leader?"},
    "getpcblock" => %{shape: :opt_read, dsl: "getpcblock"},
    "checkquest" => %{shape: :quest_check, dsl: "checkquest"},
    "questprogress" => %{shape: :quest_check, dsl: "questprogress"},
    "getpartnerid" => %{dsl: "getpartnerid", args: []},
    "getcastledata" => %{dsl: "castle_data", args: [:string, :int]},
    "gettimestr" => %{dsl: "gettimestr", args: [:string, :int]},
    "is_guild_leader" => %{shape: :opt_read, dsl: "is_guild_leader"},
    "gettimetick" => %{dsl: "gettimetick", args: [:int]},
    "gettime" => %{dsl: "gettime", args: [:int]},
    "checkre" => %{dsl: "checkre", args: [:int]},
    "vip_status" => %{dsl: "vip_status", args: [:int]},
    "checkfalcon" => %{shape: :nullary, dsl: "checkfalcon"},
    "checkriding" => %{shape: :nullary, dsl: "ismounting"},
    "ismounting" => %{shape: :nullary, dsl: "ismounting"},
    "checkcart" => %{dsl: "checkcart", args: []},
    "basicskillcheck" => %{dsl: "basicskillcheck", args: []},
    "getskilllv" => %{dsl: "getskilllv", args: [:skill]},
    "getcharid" => %{dsl: "getcharid", args: [:int]},
    "convertpcinfo" => %{dsl: "convertpcinfo", args: [:int, :int]},
    "getgmlevel" => %{dsl: "getgmlevel", args: []},
    "getguildname" => %{dsl: "getguildname", args: [:int]},
    "getlook" => %{dsl: "getlook", args: [:look]},
    "getmapusers" => %{dsl: "getmapusers", args: [:string]},
    "getareausers" => %{dsl: "getareausers", args: [:string, :int, :int, :int, :int]},
    "mobcount" => %{dsl: "mobcount", args: [:string, :string]},
    "getbrokenid" => %{dsl: "getbrokenid", args: [:int]},
    "eaclass" => %{dsl: "eaclass", args: [:int]},
    "roclass" => %{dsl: "roclass", args: [:int, :int]},
    "getwaitingroomstate" => %{dsl: "getwaitingroomstate", args: [:int, :string]}
  }

  @spec command(String.t()) :: {:ok, rule()} | :error
  def command(name) when is_binary(name), do: Map.fetch(@commands, String.downcase(name))

  @spec read(String.t()) :: {:ok, String.t()} | :error
  def read(name) when is_binary(name), do: Map.fetch(@reads, name)

  @doc "Whether `name` is a rAthena character parameter with no `@reads` mapping."
  @spec unsupported_param?(String.t()) :: boolean()
  def unsupported_param?(name) when is_binary(name),
    do: name in @params and not Map.has_key?(@reads, name)

  @spec call_read(String.t()) :: {:ok, rule()} | :error
  def call_read(name) when is_binary(name), do: Map.fetch(@call_reads, String.downcase(name))

  @doc "A global `callfunc` name mapped onto a DSL primitive, or `:error`."
  @spec function(String.t()) :: {:ok, rule()} | :error
  def function(name) when is_binary(name), do: Map.fetch(@functions, name)

  @doc """
  Maps a `warp` string target (`"Random"`, `"SavePoint"`) to the one-arg DSL
  atom form. `:error` means a literal map name.
  """
  @spec warp_target(String.t()) :: {:ok, String.t()} | :error
  def warp_target(name) when is_binary(name), do: Map.fetch(@warp_targets, name)

  @doc """
  Every supported buildin name (commands + call reads + mapped global
  functions), for the analyzer.
  """
  @spec supported?(String.t()) :: boolean()
  def supported?(name) when is_binary(name) do
    key = String.downcase(name)

    Map.has_key?(@commands, key) or Map.has_key?(@call_reads, key) or
      match?({:ok, _}, function(name))
  end
end
