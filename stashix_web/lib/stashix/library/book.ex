# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Library.Book do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @age_ratings [:unknown, :everyone, :teen, :teen_plus, :mature, :adult, :explicit]
  @adult_ratings [:mature, :adult, :explicit]

  schema "books" do
    field :title, :string
    field :issue_number, :decimal
    field :volume, :integer
    field :year, :integer
    field :page_count, :integer, default: 0
    field :language, :string, default: "en"
    field :summary, :string
    field :age_rating, Ecto.Enum, values: @age_ratings, default: :unknown
    field :adult, :boolean, default: false
    field :type, :string, default: "issue"
    field :deleted_at, :naive_datetime
    field :collection_title, :string
    field :alternative_number, :string
    field :isbn, :string
    field :upc, :string
    field :cover_date, :date
    field :store_date, :date
    field :notes, :string
    field :community_rating, :float
    field :community_rating_count, :integer
    field :source_format, :string, virtual: true
    # `%{volume => book count}` across the book's series; nil when not loaded.
    field :series_volume_counts, :map, virtual: true
    field :metadata_locked, :boolean, default: false
    field :manga_volume, :string
    field :alternate_series, :string
    field :alternate_count, :integer
    field :series_group, :string
    field :main_character_or_team, :string
    field :scan_information, :string
    field :review, :string
    field :black_and_white, :boolean
    field :manga, :string
    # Field keys (see `Stashix.Metadata.Locks`) that rescans and matching leave alone.
    field :locked_fields, {:array, :string}, default: []
    field :metadata_matched_at, :naive_datetime
    field :metadata_source, :string
    # Reader override; nil follows the file's detected kind.
    field :content_kind, Ecto.Enum, values: [:images, :text]
    # Calibre libraries: the Calibre book this mirrors, and the hash of its
    # mapped record at the last sync.
    field :calibre_id, :integer
    field :calibre_uuid, :string
    field :calibre_fingerprint, :string
    field :calibre_modified_at, :naive_datetime
    field :sort_title, :string
    # When the book joined its library; Calibre's date for Calibre books.
    field :added_at, :naive_datetime
    # 0–5 stars, halves allowed.
    field :rating, :float
    # Calibre custom columns, by label: %{"name", "type", "value"}.
    field :calibre_fields, :map, default: %{}
    # How far Calibre's own viewer got (0–1), as of the last sync.
    field :calibre_position, :float

    belongs_to :library, Stashix.Library.Library
    belongs_to :series, Stashix.Library.Series
    belongs_to :imprint, Stashix.Library.Imprint
    many_to_many :publishers, Stashix.Library.Publisher, join_through: "book_publishers", on_replace: :delete
    # The cover pages show; `covers` holds every variant (sidecars, embedded).
    has_one :cover, Stashix.Library.BookCover, where: [main: true]
    has_many :covers, Stashix.Library.BookCover
    has_many :reading_progress, Stashix.Library.ReadingProgress
    has_many :files, Stashix.Library.BookFile
    has_many :external_ids, Stashix.Library.BookExternalId
    has_many :credits, Stashix.Library.BookCredit
    has_many :genres, Stashix.Library.BookGenre
    has_many :tags, Stashix.Library.BookTag
    has_many :story_arcs, Stashix.Library.BookStoryArc
    has_many :stories, Stashix.Library.BookStory
    has_many :characters, Stashix.Library.BookCharacter
    has_many :teams, Stashix.Library.BookTeam
    has_many :universes, Stashix.Library.BookUniverse
    has_many :locations, Stashix.Library.BookLocation
    has_many :reprints, Stashix.Library.BookReprint
    has_many :urls, Stashix.Library.BookUrl
    has_many :prices, Stashix.Library.BookPrice

    timestamps()
  end

  @doc "Age ratings shown as 18+ (see `Stashix.Formatters.format_age_rating/1`)."
  def adult_ratings, do: @adult_ratings

  @doc "Whether a book is for adults: flagged as such, or rated 18+."
  def adult?(%{} = book) do
    Map.get(book, :adult) == true or Map.get(book, :age_rating) in @adult_ratings
  end

  def changeset(book, attrs) do
    book
    |> cast(attrs, [
      :title,
      :issue_number,
      :volume,
      :year,
      :page_count,
      :language,
      :summary,
      :age_rating,
      :adult,
      :type,
      :deleted_at,
      :collection_title,
      :alternative_number,
      :isbn,
      :upc,
      :cover_date,
      :store_date,
      :notes,
      :community_rating,
      :community_rating_count,
      :library_id,
      :series_id,
      :imprint_id,
      :metadata_locked,
      :metadata_matched_at,
      :metadata_source,
      :manga_volume,
      :alternate_series,
      :alternate_count,
      :series_group,
      :main_character_or_team,
      :scan_information,
      :review,
      :black_and_white,
      :manga,
      :content_kind,
      :locked_fields,
      :calibre_id,
      :calibre_uuid,
      :calibre_fingerprint,
      :calibre_modified_at,
      :sort_title,
      :added_at,
      :rating,
      :calibre_fields,
      :calibre_position
    ])
    |> validate_required([:title, :library_id])
    |> validate_inclusion(:manga, ~w(Yes No YesAndRightToLeft))
  end
end
