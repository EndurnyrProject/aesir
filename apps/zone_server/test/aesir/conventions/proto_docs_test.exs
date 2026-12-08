defmodule Aesir.ZoneServer.Conventions.ProtoDocsTest do
  @moduledoc """
  Every wire message in `apps/commons/proto/aesir.proto` carries a `//` doc comment on
  the line right above it, documenting what the message and its fields mean.
  """

  use ExUnit.Case, async: true

  alias Aesir.ZoneServer.ConventionScan

  # Legacy violators when the check landed; this list only shrinks.
  @undocumented_allowlist [
    "HomunculusAiSkillConfig",
    "HomunculusAttackCommand",
    "HomunculusCastSkillCommand",
    "HomunculusCooldown",
    "HomunculusDeleteCommand",
    "HomunculusDisplayedStats",
    "HomunculusFeedCommand",
    "HomunculusFollowCommand",
    "HomunculusHpRange",
    "HomunculusInspectCommand",
    "HomunculusLearnSkillCommand",
    "HomunculusMoveCommand",
    "HomunculusRenameCommand",
    "HomunculusReplaceAiCommand",
    "HomunculusRestCommand",
    "HomunculusSkillMetadata",
    "HomunculusStandbyCommand",
    "PetCatchResult",
    "PetCatchTargetCommand",
    "PetEggList",
    "PetEmotion",
    "PetEmotionCommand",
    "PetEquipAccessoryCommand",
    "PetEvolveCommand",
    "PetFoodResult",
    "PetMenuCommand",
    "PetRenameCommand",
    "PetSelectEggCommand",
    "PetSetAutofeedCommand",
    "RankingRequest",
    "RankingResponse",
    "SkillCast"
  ]

  test "every proto message has a doc comment" do
    [{_path, proto}] = ConventionScan.read("apps/commons/proto/aesir.proto")

    undocumented =
      for [previous, line] <- Enum.chunk_every(["" | String.split(proto, "\n")], 2, 1, :discard),
          [_line, name] <- [Regex.run(~r/^\s*message\s+(\w+)\s*\{/, line)],
          not (previous =~ ~r/^\s*\/\//),
          do: name

    ConventionScan.assert_allowlisted(
      undocumented,
      @undocumented_allowlist,
      "Document a proto message with a // comment right above it"
    )
  end
end
