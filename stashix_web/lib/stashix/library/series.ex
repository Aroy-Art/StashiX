# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Library.Series do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @comic_formats [
    :"Single Issue",
    :"Trade Paperback",
    :Hardcover,
    :"Graphic Novel",
    :Annual,
    :"Digital Chapter",
    :Omnibus,
    :Compendium,
    :Treasury,
    :"Facsimile Edition",
    :Preview
  ]

  schema "series" do
    field :name, :string
    field :sort_name, :string
    field :volume, :integer
    field :language, :string, default: "en"
    field :format, Ecto.Enum, values: @comic_formats
    field :issue_count, :integer, default: 0
    field :volume_count, :integer, default: 0
    field :start_year, :integer
    field :end_year, :integer
    field :ongoing, :boolean, default: false
    field :adult, :boolean, default: false
    field :summary, :string
    field :path, :string
    field :deleted_at, :naive_datetime
    field :cover_blurhash, :string, virtual: true
    # Ids of the second and third issues with a cover, for the fanned stack on cards.
    field :stack_book_ids, {:array, :string}, virtual: true, default: []
    # Set on cards when the series is flagged adult or holds an 18+ issue.
    field :has_adult, :boolean, virtual: true, default: false
    field :metadata_locked, :boolean, default: false
    # MetronInfo series status; `ongoing` stays the folder-derived flag.
    field :status, :string
    # Field keys (see `Stashix.Metadata.Locks`) that rescans and matching leave alone.
    field :locked_fields, {:array, :string}, default: []
    field :metadata_matched_at, :naive_datetime
    field :metadata_source, :string
    field :calibre_id, :integer
    # The series' web page (Calibre's series link).
    field :url, :string

    belongs_to :library, Stashix.Library.Library
    has_many :books, Stashix.Library.Book
    # The folder's cover pages show; `covers` holds every variant.
    has_one :cover, Stashix.Library.SeriesCover, where: [main: true]
    has_many :covers, Stashix.Library.SeriesCover
    many_to_many :publishers, Stashix.Library.Publisher, join_through: "series_publishers", on_replace: :delete
    has_many :external_ids, Stashix.Library.SeriesExternalId
    has_many :alternative_names, Stashix.Library.SeriesAlternativeName

    timestamps()
  end

  def changeset(series, attrs) do
    series
    |> cast(attrs, [
      :name,
      :sort_name,
      :summary,
      :volume,
      :language,
      :format,
      :issue_count,
      :volume_count,
      :start_year,
      :end_year,
      :ongoing,
      :adult,
      :path,
      :deleted_at,
      :library_id,
      :metadata_locked,
      :metadata_matched_at,
      :metadata_source,
      :status,
      :locked_fields,
      :calibre_id,
      :url
    ])
    |> validate_required([:name, :library_id])
    |> validate_inclusion(:status, ~w(Cancelled Completed Hiatus Ongoing))
  end
end
