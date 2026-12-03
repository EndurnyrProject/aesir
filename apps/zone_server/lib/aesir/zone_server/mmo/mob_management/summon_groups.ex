defmodule Aesir.ZoneServer.Mmo.MobManagement.SummonGroups do
  @moduledoc """
  Mode-scoped random monster groups (the `MOBG_*` pools): the Dead Branch, the
  Poring Box, the equipment polymorph pool and the like.

  A pick draws an entry uniformly, then rolls its per-million acceptance rate;
  a monster that does not exist or is a clone is skipped. After three attempts
  per entry the group's default monster is used if it exists. This is
  rejection sampling, not a weighted-total draw. The monster level cap is not
  applied (the reference's `random_monster_checklv` ships off).

  TaeKwon Mission draws share the loop with their own filters and no rate roll
  (`pick_mission/2`).
  """

  alias Aesir.ZoneServer.Mmo.DataLoader
  alias Aesir.ZoneServer.Mmo.MobManagement.MobDefinition
  alias Aesir.ZoneServer.Mmo.MobManagement.Mobs
  alias Aesir.ZoneServer.Mmo.MobManagement.Spawns

  @typedoc "A default monster and its candidate IDs with per-million acceptance rates."
  @type pool :: %{default: pos_integer(), entries: [{pos_integer(), non_neg_integer()}]}
  @typedoc "An inclusive uniform draw from 1 through the supplied upper bound."
  @type rng :: (pos_integer() -> pos_integer())

  @typedoc """
  A TaeKwon Mission draw: the initial or rerolled target, or the replacement
  after a completed mission for a player of the given base level.
  """
  @type mission_draw :: :assignment | {:replacement, pos_integer()}

  # The `MOBG_*` order: a negative monster id `-1 - type` selects the group at
  # index `type`.
  @groups ~w(branch_of_dead_tree poring_box bloody_dead_branch red_pouch_of_surprise
             classchange taekwon_mission)

  @clone_ids 3_999..20_020

  @doc """
  The group index of a `MOBG_*` script constant (`MOBG_BRANCH_OF_DEAD_TREE` is
  `0`), or `:error` for an unknown name.
  """
  @spec type(String.t()) :: {:ok, non_neg_integer()} | :error
  def type("MOBG_" <> name) do
    case Enum.find_index(@groups, &(&1 == String.downcase(name))) do
      nil -> :error
      index -> {:ok, index}
    end
  end

  def type(_name), do: :error

  @doc """
  Picks a monster of group `type` (the `MOBG_*` index: the monster id `-1 - type`
  of a script's monster command), or `0` when the group is unknown or empty.
  """
  @spec pick(non_neg_integer(), rng()) :: non_neg_integer()
  def pick(type, rng \\ &:rand.uniform/1)

  def pick(type, rng) when type in 0..5 do
    case Map.fetch(index(), Enum.at(@groups, type)) do
      {:ok, pool} -> choose(pool, rng)
      :error -> 0
    end
  end

  def pick(_type, _rng), do: 0

  @doc "Chooses from a supplied pool with the bounded rejection recipe."
  @spec choose(pool(), rng()) :: non_neg_integer()
  def choose(pool, rng) do
    draw(pool, rng, fn {_id, rate}, _mob -> rate >= 1_000_000 or rng.(1_000_000) <= rate end)
  end

  @doc """
  Draws a TaeKwon Mission target, or `0` when there is none. An assignment
  draws from the mission group; a replacement from the Dead Branch group,
  skipping monsters above `base_level`, status-immune ones and ones no map
  spawns. Neither rolls the entries' rates, and the group default is taken
  as is.
  """
  @spec pick_mission(mission_draw(), rng()) :: non_neg_integer()
  def pick_mission(draw, rng \\ &:rand.uniform/1)

  def pick_mission(:assignment = draw, rng), do: pick_group("taekwon_mission", draw, rng)

  def pick_mission({:replacement, _level} = draw, rng),
    do: pick_group("branch_of_dead_tree", draw, rng)

  defp pick_group(name, draw, rng) do
    case Map.fetch(index(), name) do
      {:ok, pool} -> choose_mission(pool, draw, rng)
      :error -> 0
    end
  end

  @doc "Chooses a TaeKwon Mission target from a supplied pool (see `pick_mission/2`)."
  @spec choose_mission(pool(), mission_draw(), rng()) :: non_neg_integer()
  def choose_mission(pool, :assignment, rng), do: draw(pool, rng, fn _entry, _mob -> true end)

  def choose_mission(pool, {:replacement, base_level}, rng) do
    spawned = Spawns.spawned_ids()

    draw(pool, rng, fn _entry, %MobDefinition{} = mob ->
      mob.level <= base_level and :status_immune not in mob.modes and
        MapSet.member?(spawned, mob.id)
    end)
  end

  defp draw(%{entries: []}, _rng, _accept?), do: 0

  defp draw(%{default: default, entries: entries}, rng, accept?) do
    choices = List.to_tuple(entries)
    draw(choices, default, tuple_size(choices) * 3, rng, accept?)
  end

  defp draw(_entries, default, 0, _rng, _accept?) do
    if match?({:ok, _}, Mobs.by_id(default)), do: default, else: 0
  end

  defp draw(entries, default, attempts, rng, accept?) do
    {id, _rate} = entry = elem(entries, rng.(tuple_size(entries)) - 1)

    with false <- id in @clone_ids,
         {:ok, mob} <- Mobs.by_id(id),
         true <- accept?.(entry, mob) do
      id
    else
      _rejected -> draw(entries, default, attempts - 1, rng, accept?)
    end
  end

  @doc "Reloads the groups after their YAML sources change."
  @spec reload() :: :ok
  def reload do
    :persistent_term.put(__MODULE__, load())
    :ok
  end

  defp index do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        groups = load()
        :persistent_term.put(__MODULE__, groups)
        groups

      groups ->
        groups
    end
  end

  defp load do
    DataLoader.load("mob_summon/groups.yml", "summon_groups_v1.etf", fn sources ->
      sources
      |> Enum.flat_map(&DataLoader.parse_file/1)
      |> Enum.reduce(%{}, &merge_row/2)
      |> Map.new(fn {name, {default, entries}} ->
        {name, %{default: default, entries: Enum.sort(entries)}}
      end)
    end)
  end

  defp merge_row(row, groups) do
    {default, entries} = Map.get(groups, row["group"], {nil, %{}})
    entries = Enum.reduce(Map.get(row, "entries", []), entries, &put_entry/2)
    Map.put(groups, row["group"], {Map.get(row, "default", default), entries})
  end

  defp put_entry(entry, acc) do
    id = Map.fetch!(entry, "id")
    rate = Map.fetch!(entry, "rate")

    if rate == 0, do: Map.delete(acc, id), else: Map.put(acc, id, rate)
  end
end
