defmodule Aesir.Commons.Models.CharacterStatus do
  @moduledoc """
  CharacterStatus model persisting a character's active status effects across
  logouts.

  Rows are written on logout and consumed (loaded then deleted) on login, so
  the table only holds statuses of characters that are currently offline.
  `remaining_ms` stores how much of the status' duration was left at save
  time; `nil` means the status is permanent or otherwise infinite.
  `next_tick_ms` stores how much was left until a ticking status's next tick
  (`nil` for a tickless status), so a restore keeps the tick phase.
  `source_type` stores the unit type of the status source (`"player"`,
  `"mob"`, ...), so a restored status resolves its source as the right kind of
  unit; it is `nil` only for rows saved before it existed. Runtime-only fields
  of a status instance (`state`, `phase`) are not persisted — the effect's `on_apply`
  rebuilds them on restore.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Aesir.Commons.Models.Character

  @type t :: %__MODULE__{
          id: integer() | nil,
          char_id: integer() | nil,
          status_type: String.t(),
          val1: integer(),
          val2: integer(),
          val3: integer(),
          val4: integer(),
          return_map: String.t() | nil,
          tick: integer(),
          flag: integer(),
          source_id: integer() | nil,
          source_type: String.t() | nil,
          remaining_ms: integer() | nil,
          next_tick_ms: integer() | nil,
          character: Character.t() | Ecto.Association.NotLoaded.t(),
          inserted_at: NaiveDateTime.t() | nil,
          updated_at: NaiveDateTime.t() | nil
        }

  schema "character_statuses" do
    belongs_to :character, Character, foreign_key: :char_id

    field :status_type, :string
    field :val1, :integer, default: 0
    field :val2, :integer, default: 0
    field :val3, :integer, default: 0
    field :val4, :integer, default: 0
    field :return_map, :string
    field :tick, :integer, default: 0
    field :flag, :integer, default: 0
    field :source_id, :integer
    field :source_type, :string
    field :remaining_ms, :integer
    field :next_tick_ms, :integer

    timestamps()
  end

  @doc """
  Creates a changeset for a persisted character status.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(status, attrs) do
    status
    |> cast(attrs, [
      :char_id,
      :status_type,
      :val1,
      :val2,
      :val3,
      :val4,
      :return_map,
      :tick,
      :flag,
      :source_id,
      :source_type,
      :remaining_ms,
      :next_tick_ms
    ])
    |> validate_required([:char_id, :status_type])
    |> unique_constraint([:char_id, :status_type])
    |> foreign_key_constraint(:char_id)
  end
end
