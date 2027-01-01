defmodule Aesir.ZoneServer.Mmo.SkillTree do
  @moduledoc """
  Skill-tree data: per-job learnable skills, their caps, level minimums and
  prerequisites.

  Authored or imported as aegis-named YAML under the active mode's
  `priv/db/<mode>/skill_tree/*.yml` directory and loaded the same way as
  `JobManagement.Jobs` / `StatPoint`: built once and cached in `:persistent_term`,
  with `reload/0` to rebuild after a data change.

  Building the index:

    1. Parse every job's YAML block.
    2. Flatten `inherit` chains (`flatten_inherit/1`) - a parent's tree is merged
       into the child, with the child's own entries overriding by name.
       `exclude: true` deletes that name from the current tree;
       `exclude_inherit: true` keeps the defining job's entry but prevents
       descendants from inheriting it.
    3. Resolve each entry's aegis name to a numeric skill id via `Skill.Catalog`
       and each `job` name to a job id via `AvailableJobs`.
    4. Filter to skills present in `Catalog` (a tree can never gate on a skill
       with no compiled behaviour); a dropped entry is logged as a warning, and a
       prerequisite naming an unimplemented skill is dropped from `requires`.
    5. Index `job_id => %{skill_id => Entry}`.
  """

  require Logger

  import Bitwise

  alias Aesir.ZoneServer.Db.Source
  alias Aesir.ZoneServer.Mmo.DataLoader
  alias Aesir.ZoneServer.Mmo.JobManagement.AvailableJobs
  alias Aesir.ZoneServer.Mmo.JobManagement.JobLineage
  alias Aesir.ZoneServer.Mmo.JobManagement.JobMapid
  alias Aesir.ZoneServer.Mmo.Skill.Catalog
  alias Aesir.ZoneServer.Mmo.Skill.Definition
  alias Aesir.ZoneServer.Mmo.Skill.Learned
  alias Aesir.ZoneServer.Mmo.SkillTree.Entry
  alias Aesir.ZoneServer.Mmo.SkillTree.LearningJob
  alias Aesir.ZoneServer.Mmo.SoulLink
  alias Aesir.ZoneServer.Unit.Player.Stats.PlayerProgression

  @pt_key __MODULE__
  @basic_skill 1

  # Whistle/Humming, Assassin Cross of Sunset/Don't Forget Me, Poem of
  # Bragi/Fortune's Kiss and Apple of Idun/Service for You.
  @song_pairs [{319, 327}, {320, 328}, {321, 329}, {322, 330}]
  @linked_song_level 10

  @typedoc "Temporary skill levels held on top of the learned ones, `%{skill_id => level}`."
  @type overlay :: %{pos_integer() => pos_integer()}

  @typedoc """
  An own-schema entry before skill/job resolution.

  `"exclude" => true` is a deletion marker: it removes the named inherited
  entry from the current job. `"exclude_inherit" => true` is an inheritance
  marker: the defining job keeps the entry, but jobs inheriting that tree do
  not receive it. Both markers are internal to flattening and never appear in
  resolved `Entry` structs.
  """
  @type raw_entry :: %{required(String.t()) => term()}

  @type tree :: %{non_neg_integer() => Entry.t()}
  @type index :: %{non_neg_integer() => tree()}

  @typedoc """
  A single tree entry annotated for the client view (see `available_for/1`).

  A plain map (no struct) so the network layer can consume it directly:

    * `:skill_id`       - numeric skill id
    * `:owner_job_id`   - job that originally owns the skill (mage for an
      inherited `MG_FROSTDIVER`, not the viewing job)
    * `:level`          - current learned level (`0` = available, not learned)
    * `:max_level`      - job-specific cap for this skill
    * `:requires`       - prerequisite `[{req_skill_id, req_level}]`
    * `:base_level`     - minimum base level to learn
    * `:job_level`      - minimum job level to learn
    * `:upgradable`     - `true` when `can_learn/2` for this skill returns `:ok`
  """
  @type view_entry :: %{
          skill_id: non_neg_integer(),
          owner_job_id: non_neg_integer(),
          level: non_neg_integer(),
          max_level: pos_integer(),
          requires: [{non_neg_integer(), pos_integer()}],
          base_level: non_neg_integer(),
          job_level: non_neg_integer(),
          upgradable: boolean()
        }

  @type reason ::
          :not_in_tree
          | :no_skill_points
          | :max_level
          | :missing_prerequisite
          | :level_too_low

  @doc """
  Returns the resolved tree for `job_id` as `%{skill_id => Entry}`, or `%{}` when
  the job has no tree.
  """
  @spec tree_for(non_neg_integer()) :: tree()
  def tree_for(job_id), do: Map.get(index(), job_id, %{})

  @doc """
  Returns a single tree `Entry` for `job_id`/`skill_id`, or `:error`.
  """
  @spec entry(non_neg_integer(), non_neg_integer()) :: {:ok, Entry.t()} | :error
  def entry(job_id, skill_id), do: job_id |> tree_for() |> Map.fetch(skill_id)

  @doc """
  Authoritative gate for learning/raising a skill by one level.

  Uses the tree reached by spent points and checks, in this order:

    1. the skill is in the job's tree (else `{:error, :not_in_tree}`);
    2. the player has a skill point to spend (else `{:error, :no_skill_points}`);
    3. the current level is below the entry's `max_level` (else `{:error, :max_level}`);
    4. every prerequisite `{req_id, req_lv}` is satisfied (else
       `{:error, :missing_prerequisite}`);
    5. the player meets the base/job level minimums (else `{:error, :level_too_low}`).
  """
  @spec can_learn(PlayerProgression.t(), non_neg_integer()) :: :ok | {:error, reason()}
  def can_learn(%PlayerProgression{} = progression, skill_id) do
    case {entry(reached_job(progression), skill_id), Catalog.by_id(skill_id)} do
      {{:ok, _entry}, {:ok, %Definition{quest_skill: true}}} -> {:error, :not_in_tree}
      {{:ok, _entry}, {:ok, %Definition{spirit_skill: true}}} -> {:error, :not_in_tree}
      {{:ok, entry}, _definition} -> can_learn_entry(progression, entry)
      {:error, _definition} -> {:error, :not_in_tree}
    end
  end

  @doc """
  Same gate as `can_learn/2` but against an already-resolved `Entry`, skipping
  the tree lookup. The skill is assumed to be in the player's tree.
  """
  @spec can_learn_entry(PlayerProgression.t(), Entry.t()) :: :ok | {:error, reason()}
  def can_learn_entry(%PlayerProgression{} = progression, %Entry{} = entry) do
    cond do
      progression.skill_point <= 0 ->
        {:error, :no_skill_points}

      Learned.learned_level(progression.learned_skills, entry.skill_id) >=
          cap(progression.job_id, entry) ->
        {:error, :max_level}

      not requirements_met?(progression.learned_skills, entry.requires) ->
        {:error, :missing_prerequisite}

      not levels_met?(progression, entry) ->
        {:error, :level_too_low}

      true ->
        :ok
    end
  end

  @doc """
  Spends one skill point to learn or raise `skill_id` by one level.

  Runs `can_learn/2`; on `:ok` returns the progression with the skill's level
  bumped `+1` and `skill_point` decremented; otherwise returns the
  `{:error, reason}` and leaves the progression untouched.
  """
  @spec learn(PlayerProgression.t(), non_neg_integer()) ::
          {:ok, PlayerProgression.t()} | {:error, reason()}
  def learn(%PlayerProgression{} = progression, skill_id) do
    with :ok <- can_learn(progression, skill_id) do
      level = Learned.learned_level(progression.learned_skills, skill_id)
      learned = Map.put(progression.learned_skills, skill_id, level + 1)
      {:ok, %{progression | learned_skills: learned, skill_point: progression.skill_point - 1}}
    end
  end

  @doc """
  The tree reached by spent points as a list of `view_entry` maps, each annotated with
  the current level and an `upgradable` flag (`true` iff `can_learn/2` for that
  skill returns `:ok`). Drives the client skill list.
  """
  @spec available_for(PlayerProgression.t()) :: [view_entry()]
  def available_for(%PlayerProgression{job_id: job_id} = progression) do
    tree = tree_for(reached_job(progression))

    tree_entries =
      tree
      |> Map.values()
      |> Enum.flat_map(&available_tree_entry(&1, progression))

    granted_quest_entries =
      progression.learned_skills
      |> Enum.reject(fn {skill_id, _level} -> Map.has_key?(tree, skill_id) end)
      |> Enum.flat_map(fn {skill_id, level} ->
        case Catalog.by_id(skill_id) do
          {:ok, %Definition{quest_skill: true} = definition} ->
            available_quest_entry(definition, level, job_id)

          _not_quest ->
            []
        end
      end)

    tree_entries ++ granted_quest_entries
  end

  defp available_tree_entry(%Entry{} = entry, progression) do
    case Catalog.by_id(entry.skill_id) do
      {:ok, %Definition{quest_skill: true} = definition} ->
        level = Learned.learned_level(progression.learned_skills, entry.skill_id)
        available_quest_entry(definition, level, progression.job_id)

      {:ok, %Definition{spirit_skill: true}} ->
        []

      _not_quest ->
        [
          %{
            skill_id: entry.skill_id,
            owner_job_id: entry.owner_job_id,
            level: Learned.learned_level(progression.learned_skills, entry.skill_id),
            max_level: cap(progression.job_id, entry),
            requires: entry.requires,
            base_level: entry.base_level,
            job_level: entry.job_level,
            upgradable: can_learn_entry(progression, entry) == :ok
          }
        ]
    end
  end

  defp available_quest_entry(%Definition{} = definition, level, job_id) do
    if level > 0 and quest_skill_available?(job_id, definition) do
      [
        %{
          skill_id: definition.id,
          owner_job_id: quest_owner_job_id!(definition, job_id),
          level: level,
          max_level: definition.max_level,
          requires: [],
          base_level: 0,
          job_level: 0,
          upgradable: false
        }
      ]
    else
      []
    end
  end

  @doc "Accepts all-job quest skills and skills owned by the current job's lineage."
  @spec quest_skill_available?(non_neg_integer(), Definition.t()) :: boolean()
  def quest_skill_available?(job_id, %Definition{quest_skill: true} = definition) do
    JobLineage.descendant_or_self?(job_id, quest_owner_job_id!(definition, job_id))
  end

  def quest_skill_available?(_job_id, %Definition{quest_skill: false}), do: true

  @doc "Whether the skill is lent by a soul link rather than learned."
  @spec spirit_skill?(pos_integer()) :: boolean()
  def spirit_skill?(skill_id),
    do: match?({:ok, %Definition{spirit_skill: true}}, Catalog.by_id(skill_id))

  defp quest_owner_job_id!(%Definition{quest_owner_job: :all}, job_id), do: job_id

  defp quest_owner_job_id!(%Definition{quest_owner_job: owner}, _job_id) do
    {:ok, owner_job_id} = AvailableJobs.job_name_to_id(owner)
    owner_job_id
  end

  @doc """
  Refunds a player's learned skills into `skill_point` (rAthena `resetskill`).

  Sums the levels of every non-exempt learned skill back into `skill_point` and
  reduces `learned_skills` to the exempt set. `NV_BASIC` is exempt (kept, not
  refunded) unless the player is Novice-classed (Novice, Novice High, or Baby
  Novice), in which case it is refunded like any other skill. Super Novice keeps
  it. The job id is unchanged.
  """
  @spec reset_skills(PlayerProgression.t()) :: PlayerProgression.t()
  def reset_skills(%PlayerProgression{} = progression) do
    {kept, refundable} = Map.split(progression.learned_skills, exempt_skills(progression))
    refund = refundable |> Map.values() |> Enum.sum()

    %{progression | learned_skills: kept, skill_point: progression.skill_point + refund}
  end

  @doc """
  The TaeKwon ranker's skill tree. For `eligible?` (`TaekwonRanker.eligible?/3`)
  with no unspent skill point, every skill of the tree of the job the spent
  points reach is held at the player's cap as a temporary level (the overlay),
  quest skills excepted (no wedding skill, which the rule also leaves out, has a
  catalog module). Spent points below a Novice's (its job level cap less one)
  count as a Novice, which gets nothing, or a Baby Novice for a baby.

  Basic Skill is the exception: it is raised to its cap as a learned level,
  which stays after the rank is lost. Every other learned level is kept as is,
  so dropping the overlay restores it.
  """
  @spec ranker_tree(PlayerProgression.t(), boolean()) :: {PlayerProgression.t(), overlay()}
  def ranker_tree(%PlayerProgression{skill_point: 0} = progression, true) do
    case reached_job(progression) do
      0 -> {progression, %{}}
      job_id -> rank(progression, tree_for(job_id))
    end
  end

  def ranker_tree(%PlayerProgression{} = progression, _eligible?), do: {progression, %{}}

  defp rank(progression, tree) do
    overlay =
      for {skill_id, entry} <- tree, not quest_skill?(skill_id), into: %{} do
        {skill_id, cap(progression.job_id, entry)}
      end

    {basic, overlay} = Map.pop(overlay, @basic_skill)
    {raise_basic_skill(progression, basic), overlay}
  end

  defp raise_basic_skill(progression, nil), do: progression

  defp raise_basic_skill(progression, cap) do
    learned = Map.update(progression.learned_skills, @basic_skill, cap, &max(&1, cap))
    %{progression | learned_skills: learned}
  end

  @doc """
  The skills a held soul link lends on top of the learned ones, none without a
  link. They come from the tree of the job the spent points reach, as learning
  does:

    * each spirit skill not already known whose prerequisites and level minimums
      are met, at level 1. Only learned levels count as prerequisites;
    * for a Bard or Dancer link, the other half's song for each of the tree's
      songs learned at 10, at 10.
  """
  @spec link_tree(PlayerProgression.t(), SoulLink.link() | nil) :: overlay()
  def link_tree(%PlayerProgression{}, nil), do: %{}

  def link_tree(%PlayerProgression{learned_skills: learned} = progression, link) do
    tree = tree_for(reached_job(progression))

    spirit_skills =
      for {skill_id, entry} <- tree,
          spirit_skill?(skill_id),
          Learned.learned_level(learned, skill_id) == 0,
          levels_met?(progression, entry),
          requirements_met?(learned, entry.requires),
          into: %{},
          do: {skill_id, 1}

    if link == :bard_dancer,
      do: Map.merge(spirit_skills, counterpart_songs(tree, learned)),
      else: spirit_skills
  end

  defp counterpart_songs(tree, learned) do
    for {bard, dancer} <- @song_pairs,
        {own, counterpart} <- [{bard, dancer}, {dancer, bard}],
        Map.has_key?(tree, own),
        Learned.learned_level(learned, own) >= @linked_song_level,
        Learned.learned_level(learned, counterpart) < @linked_song_level,
        into: %{},
        do: {counterpart, @linked_song_level}
  end

  defp cap(job_id, %Entry{skill_id: skill_id} = entry) do
    case entry(job_id, skill_id) do
      {:ok, own} -> own.max_level
      :error -> entry.max_level
    end
  end

  defp quest_skill?(skill_id),
    do: match?({:ok, %Definition{quest_skill: true}}, Catalog.by_id(skill_id))

  defp reached_job(progression) do
    spent =
      for {id, level} <- progression.learned_skills, not quest_skill?(id), reduce: 0 do
        total -> total + level
      end

    LearningJob.reached(progression, spent)
  end

  @doc "Returns learned skill IDs whose catalog definitions mark them as permanent quest skills."
  @spec permanent_skill_ids(Learned.t()) :: [non_neg_integer()]
  def permanent_skill_ids(learned_skills) do
    Enum.flat_map(learned_skills, fn {skill_id, _level} ->
      case Catalog.by_id(skill_id) do
        {:ok, %Definition{quest_skill: true}} -> [skill_id]
        _not_quest -> []
      end
    end)
  end

  @spec exempt_skills(PlayerProgression.t()) :: [non_neg_integer()]
  defp exempt_skills(%PlayerProgression{job_id: job_id, learned_skills: learned_skills}) do
    basic =
      if novice_family?(job_id) do
        []
      else
        case Catalog.by_name(:nv_basic) do
          {:ok, %{id: id}} -> [id]
          :error -> []
        end
      end

    basic ++ permanent_skill_ids(learned_skills)
  end

  # Novice, Novice High and Baby Novice: the Novice second-class mask, which
  # neither a Super Novice nor a TaeKwon-family job has.
  @spec novice_family?(non_neg_integer()) :: boolean()
  defp novice_family?(job_id) do
    {:ok, second_mask} = JobMapid.constant("EAJ_UPPERMASK")
    mapid = JobMapid.from_job(job_id)
    mapid >= 0 and band(mapid, second_mask) == 0
  end

  defp levels_met?(progression, entry),
    do: progression.base_level >= entry.base_level and progression.job_level >= entry.job_level

  @spec requirements_met?(Learned.t(), [{non_neg_integer(), pos_integer()}]) :: boolean()
  defp requirements_met?(learned, requires) do
    Enum.all?(requires, fn {req_id, req_lv} ->
      Learned.learned_level(learned, req_id) >= req_lv
    end)
  end

  @doc """
  Rebuilds the cached index after editing the data files in a running session.
  """
  @spec reload() :: :ok
  def reload do
    :persistent_term.put(@pt_key, build_index(sources()))
    :ok
  end

  @doc """
  Flattens `inherit` chains over raw, name-keyed job data.

  Input is `%{job_name => job}` where `job` is either a bare list of entry maps
  (no inheritance) or `%{inherit: [parent_name], tree: [entry_map]}`. Returns
  `%{job_name => [entry_map]}` with parent entries merged in: a child entry
  overrides an inherited one with the same `"name"`. An own
  `"exclude" => true` entry removes that name from the current tree. An own
  `"exclude_inherit" => true` entry remains in the defining job but is omitted
  whenever that job is flattened as a parent; a descendant can restore the
  skill by defining it again. Both markers are stripped from the returned maps.
  Parent order is preserved, so duplicate names from multiple parents retain the
  existing deterministic last-parent-wins behavior during resolution. Each
  surviving entry carries an `"owner_job"` key naming the job it originated from
  (the parent for inherited entries, the job itself for its own). Pure - no
  process, no resolution against the skill/job registries.
  """
  @spec flatten_inherit(map()) :: %{String.t() => [raw_entry()]}
  def flatten_inherit(jobs) do
    Map.new(jobs, fn {name, _job} ->
      flattened = name |> flatten_job(jobs) |> Enum.map(&strip_internal_markers/1)
      {name, flattened}
    end)
  end

  @spec flatten_job(String.t(), map()) :: [map()]
  defp flatten_job(name, jobs) do
    case Map.fetch(jobs, name) do
      {:ok, raw} ->
        job = normalize_job(raw)

        inherited =
          Enum.flat_map(job.inherit, fn parent ->
            parent
            |> flatten_job(jobs)
            |> Enum.reject(&(&1["exclude_inherit"] == true))
          end)

        own = Enum.map(job.tree, &Map.put(&1, "owner_job", name))
        merge_tree(inherited, own)

      :error ->
        Logger.warning("[SkillTree] inherited job #{inspect(name)} has no tree, skipping")
        []
    end
  end

  @spec normalize_job(term()) :: %{inherit: [String.t()], tree: [map()]}
  defp normalize_job(job) when is_list(job), do: %{inherit: [], tree: job}

  defp normalize_job(%{tree: tree} = job),
    do: %{inherit: Map.get(job, :inherit, []), tree: tree}

  defp normalize_job(job) when is_map(job) do
    %{inherit: Map.get(job, "inherit", []), tree: Map.get(job, "tree", [])}
  end

  @spec strip_internal_markers(raw_entry()) :: raw_entry()
  defp strip_internal_markers(entry) do
    entry
    |> Map.delete("exclude")
    |> Map.delete("exclude_inherit")
  end

  @spec merge_tree([map()], [map()]) :: [map()]
  defp merge_tree(inherited, own) do
    {excluded, kept} = Enum.split_with(own, &(&1["exclude"] == true))
    excluded_names = MapSet.new(excluded, & &1["name"])
    own_names = MapSet.new(kept, & &1["name"])

    surviving =
      Enum.reject(inherited, fn entry ->
        MapSet.member?(excluded_names, entry["name"]) or
          MapSet.member?(own_names, entry["name"])
      end)

    surviving ++ kept
  end

  @spec index() :: index()
  defp index do
    case :persistent_term.get(@pt_key, nil) do
      nil ->
        built = build_index(sources())
        :persistent_term.put(@pt_key, built)
        built

      built ->
        built
    end
  end

  @spec sources() :: [Path.t()]
  defp sources, do: Source.sources("skill_tree")

  @spec build_index([Path.t()]) :: index()
  defp build_index(sources) do
    names = name_to_id()

    sources
    |> raw_jobs()
    |> flatten_inherit()
    |> Map.new(fn {job_name, entries} -> {job_name, resolve_tree(job_name, entries, names)} end)
    |> Enum.reduce(%{}, &index_job/2)
  end

  @spec raw_jobs([Path.t()]) :: %{String.t() => map()}
  defp raw_jobs(sources) do
    sources
    |> Enum.flat_map(&DataLoader.parse_file/1)
    |> DataLoader.merge_by_key(& &1["job"])
    |> Map.new(fn job -> {job["job"], job} end)
  end

  @spec index_job({String.t(), tree()}, index()) :: index()
  # Job names come from the shipped `priv/db` job trees.
  # sobelow_skip ["DOS.StringToAtom"]
  defp index_job({job_name, tree}, acc) do
    case AvailableJobs.job_name_to_id(String.to_atom(job_name)) do
      {:ok, job_id} ->
        Map.put(acc, job_id, tree)

      {:error, :unknown_job} ->
        Logger.warning("[SkillTree] unknown job #{inspect(job_name)}, skipping its tree")
        acc
    end
  end

  @spec resolve_tree(String.t(), [map()], %{String.t() => non_neg_integer()}) :: tree()
  defp resolve_tree(job_name, entries, names) do
    entries
    |> Enum.flat_map(&resolve_entry(job_name, &1, names))
    |> Map.new(&{&1.skill_id, &1})
  end

  @spec resolve_entry(String.t(), map(), %{String.t() => non_neg_integer()}) :: [Entry.t()]
  defp resolve_entry(job_name, entry, names) do
    case resolve_skill_id(names, entry["name"]) do
      {:ok, skill_id} ->
        [
          %Entry{
            skill_id: skill_id,
            owner_job_id: resolve_owner_job_id(job_name, entry),
            max_level: entry["max_level"],
            base_level: Map.get(entry, "base_level", 0),
            job_level: Map.get(entry, "job_level", 0),
            requires: resolve_requires(Map.get(entry, "requires", []), names)
          }
        ]

      :error ->
        Logger.debug(
          "[SkillTree] #{job_name} tree references unimplemented skill " <>
            "#{inspect(entry["name"])}, dropping it"
        )

        []
    end
  end

  @spec resolve_requires([map()], %{String.t() => non_neg_integer()}) ::
          [{non_neg_integer(), pos_integer()}]
  defp resolve_requires(requires, names) do
    Enum.flat_map(requires, fn req ->
      case resolve_skill_id(names, req["name"]) do
        {:ok, skill_id} ->
          [{skill_id, req["level"]}]

        :error ->
          Logger.debug(
            "[SkillTree] dropping prerequisite on unimplemented skill #{inspect(req["name"])}"
          )

          []
      end
    end)
  end

  @spec resolve_owner_job_id(String.t(), map()) :: non_neg_integer()
  # Job names come from the shipped `priv/db` job trees.
  # sobelow_skip ["DOS.StringToAtom"]
  defp resolve_owner_job_id(job_name, entry) do
    owner = Map.get(entry, "owner_job", job_name)

    case AvailableJobs.job_name_to_id(String.to_atom(owner)) do
      {:ok, job_id} ->
        job_id

      {:error, :unknown_job} ->
        Logger.warning(
          "[SkillTree] skill #{inspect(entry["name"])} owned by unknown job " <>
            "#{inspect(owner)}, owner_job_id left unresolved as 0"
        )

        0
    end
  end

  @spec resolve_skill_id(%{String.t() => non_neg_integer()}, String.t()) ::
          {:ok, non_neg_integer()} | :error
  defp resolve_skill_id(names, name), do: Map.fetch(names, String.upcase(name))

  @spec name_to_id() :: %{String.t() => non_neg_integer()}
  defp name_to_id do
    Map.new(Catalog.all(), fn definition ->
      {definition.name |> Atom.to_string() |> String.upcase(), definition.id}
    end)
  end
end
