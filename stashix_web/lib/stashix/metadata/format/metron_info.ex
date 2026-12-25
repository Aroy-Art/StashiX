# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Metadata.Format.MetronInfo do
  @moduledoc """
  Reads and writes MetronInfo.xml (https://metron-project.github.io/docs/metroninfo).

  Supported schema versions: #{Enum.join(~w(1.0 1.1 1.2), ", ")}.

    * `parse/1` accepts any version (the union of all elements) and returns a
      `Stashix.Metadata.Record` map.
    * `build/2` writes the requested version (default `"1.2"`): only elements
      that version defines, with values coerced to its enums and patterns.

  Version differences:

    * 1.1 adds `AlternativeNumber` and `CommunityRating`.
    * 1.2 adds `Series/EndYear`, `Series/Status`, `Series/Summary`, and widens
      `lang` from two lowercase letters to a BCP 47 tag.

  MetronInfo has no Title element: story names carry the title, and the first
  story is read as the book title. `build/2` therefore always leads `<Stories>`
  with the record's title.
  """
  import Stashix.Metadata.Format.XML

  alias Stashix.Metadata.Record

  @versions ~w(1.0 1.1 1.2)
  @latest "1.2"

  def versions, do: @versions
  def latest, do: @latest

  @sources ["AniList", "Comic Vine", "Grand Comics Database", "Kitsu", "MangaDex", "MangaUpdates"] ++
             ["Marvel", "Metron", "MyAnimeList", "League of Comic Geeks"]

  @formats ["Annual", "Digital Chapter", "Graphic Novel", "Hardcover", "Limited Series", "Omnibus"] ++
             ["One-Shot", "Single Issue", "Trade Paperback"]

  @statuses ~w(Cancelled Completed Hiatus Ongoing)

  @roles ["Writer", "Script", "Story", "Plot", "Interviewer", "Artist", "Penciller", "Breakdowns"] ++
           ["Illustrator", "Layouts", "Inker", "Embellisher", "Finishes", "Ink Assists", "Colorist"] ++
           ["Color Separations", "Color Assists", "Color Flats", "Digital Art Technician", "Gray Tone"] ++
           ["Letterer", "Cover", "Editor", "Consulting Editor", "Assistant Editor", "Associate Editor"] ++
           ["Group Editor", "Senior Editor", "Managing Editor", "Collection Editor", "Production"] ++
           ["Designer", "Logo Design", "Translator", "Supervising Editor", "Executive Editor"] ++
           ["Editor In Chief", "President", "Publisher", "Chief Creative Officer", "Executive Producer", "Other"]

  @role_lookup Map.new(@roles, &{String.downcase(&1), &1})

  @age_ratings %{
    everyone: "Everyone",
    teen: "Teen",
    teen_plus: "Teen Plus",
    mature: "Mature",
    explicit: "Explicit",
    adult: "Adult"
  }
  @age_ratings_in Map.new(@age_ratings, fn {k, v} -> {String.downcase(v), k} end)
                  |> Map.put("unknown", :unknown)

  # Format labels taggers put into <Stories> instead of a real title.
  @format_descriptors ~w(tpb hc ogn gn annual special deluxe omnibus compendium digest hardcover paperback)

  ## Reading

  @doc "Parses MetronInfo XML of any supported version into a record."
  @spec parse(binary()) :: {:ok, Record.t()} | {:error, term()}
  def parse(xml) when is_binary(xml) do
    with {:ok, doc} <- parse_document(xml) do
      if name(doc) == "MetronInfo", do: {:ok, read(doc)}, else: {:error, :not_metroninfo}
    end
  end

  @doc """
  The lowest schema version that defines every element in the document. A
  hint only: a v1.2 writer that left out the new elements reads as 1.0.
  """
  @spec detect_version(binary()) :: String.t() | nil
  def detect_version(xml) do
    with {:ok, doc} <- parse_document(xml), "MetronInfo" <- name(doc) do
      series = child(doc, "Series")
      lang = attr(series, "lang") || ""

      cond do
        Enum.any?(~w(EndYear Status Summary), &child(series, &1)) ->
          "1.2"

        lang != "" and not String.match?(lang, ~r/^[a-z][a-z]$/) ->
          "1.2"

        Enum.any?(~w(AlternativeNumber CommunityRating), &child(doc, &1)) ->
          "1.1"

        true ->
          "1.0"
      end
    else
      _ -> nil
    end
  end

  defp read(doc) do
    t = fn path -> doc |> at(path) |> text() |> blank_to_nil() end
    a = fn path, name -> doc |> at(path) |> attr(name) |> blank_to_nil() end
    cover_date = parse_date(t.(~w(CoverDate)))
    store_date = parse_date(t.(~w(StoreDate)))
    series_name = t.(~w(Series Name))
    stories = resources(doc, ~w(Stories Story))

    %{}
    |> put(:external_ids, external_ids(doc))
    |> put(:publisher, t.(~w(Publisher Name)))
    |> put(:imprint, t.(~w(Publisher Imprint)))
    |> put(:series, series_name)
    |> put(:series_source_id, a.(~w(Series), "id"))
    |> put(:language, a.(~w(Series), "lang"))
    |> put(:series_sort_name, t.(~w(Series SortName)))
    |> put(:volume, parse_int(t.(~w(Series Volume))))
    |> put(:series_format, t.(~w(Series Format)))
    |> put(:series_start_year, parse_int(t.(~w(Series StartYear))))
    |> put(:series_end_year, parse_int(t.(~w(Series EndYear))))
    |> put(:series_status, t.(~w(Series Status)))
    |> put(:series_issue_count, parse_int(t.(~w(Series IssueCount))))
    |> put(:series_volume_count, parse_int(t.(~w(Series VolumeCount))))
    |> put(:series_summary, t.(~w(Series Summary)))
    |> put(:series_alternative_names, alternative_names(doc))
    |> put(:manga_volume, t.(~w(MangaVolume)))
    |> put(:collection_title, t.(~w(CollectionTitle)))
    |> put(:issue_number, parse_decimal(t.(~w(Number))))
    |> put(:alternative_number, t.(~w(AlternativeNumber)))
    |> put(:stories, stories)
    |> put(:title, title(stories, series_name))
    |> put(:summary, t.(~w(Summary)))
    |> put(:prices, prices(doc))
    |> put(:cover_date, cover_date)
    |> put(:store_date, store_date)
    # No Year element; derive it from the dates.
    |> put(:year, (cover_date && cover_date.year) || (store_date && store_date.year))
    |> put(:page_count, parse_int(t.(~w(PageCount))))
    |> put(:notes, t.(~w(Notes)))
    |> put(:genres, texts(doc, ~w(Genres Genre)))
    |> put(:tags, texts(doc, ~w(Tags Tag)))
    |> put(:arcs, arcs(doc))
    |> put(:characters, resources(doc, ~w(Characters Character)))
    |> put(:teams, resources(doc, ~w(Teams Team)))
    |> put(:universes, universes(doc))
    |> put(:locations, resources(doc, ~w(Locations Location)))
    |> put(:reprints, resources(doc, ~w(Reprints Reprint)))
    |> put(:isbn, t.(~w(GTIN ISBN)))
    |> put(:upc, t.(~w(GTIN UPC)))
    |> put(:age_rating, Map.get(@age_ratings_in, String.downcase(t.(~w(AgeRating)) || "")))
    |> put(:community_rating, parse_float(t.(~w(CommunityRating AverageRating))))
    |> put(:community_rating_count, parse_int(t.(~w(CommunityRating RatingCount))))
    |> put(:urls, urls(doc))
    |> put(:credits, credits(doc))
    |> put(:last_modified, last_modified(t.(~w(LastModified))))
  end

  # The first story is the title unless it's only a format label (alone or
  # combined, e.g. "TPB/HC"); standalones then fall back to the series name.
  defp title([], series_name), do: series_name

  defp title([%{name: name} | _], series_name) do
    if format_descriptor?(name), do: series_name, else: name
  end

  defp format_descriptor?(name) do
    name
    |> String.downcase()
    |> String.split("/")
    |> Enum.all?(&(String.trim(&1) in @format_descriptors))
  end

  defp texts(doc, path), do: doc |> all(path) |> Enum.map(&blank_to_nil(text(&1))) |> Enum.reject(&is_nil/1)

  defp resources(doc, path) do
    doc
    |> all(path)
    |> Enum.flat_map(fn r ->
      case blank_to_nil(text(r)) do
        nil -> []
        name -> [%{name: name, external_id: blank_to_nil(attr(r, "id"))}]
      end
    end)
  end

  defp alternative_names(doc) do
    doc
    |> all(~w(Series AlternativeNames AlternativeName))
    |> Enum.flat_map(fn a ->
      case blank_to_nil(text(a)) do
        nil -> []
        name -> [%{name: name, lang: blank_to_nil(attr(a, "lang")) || "en", external_id: blank_to_nil(attr(a, "id"))}]
      end
    end)
  end

  defp arcs(doc) do
    doc
    |> all(~w(Arcs Arc))
    |> Enum.flat_map(fn a ->
      case blank_to_nil(text(child(a, "Name"))) do
        nil ->
          []

        name ->
          [%{name: name, arc_number: parse_int(text(child(a, "Number"))), external_id: blank_to_nil(attr(a, "id"))}]
      end
    end)
  end

  defp universes(doc) do
    doc
    |> all(~w(Universes Universe))
    |> Enum.flat_map(fn u ->
      case blank_to_nil(text(child(u, "Name"))) do
        nil ->
          []

        name ->
          [
            %{
              name: name,
              designation: blank_to_nil(text(child(u, "Designation"))),
              external_id: blank_to_nil(attr(u, "id"))
            }
          ]
      end
    end)
  end

  defp credits(doc) do
    doc
    |> all(~w(Credits Credit))
    |> Enum.flat_map(fn c ->
      creator = child(c, "Creator")

      case blank_to_nil(text(creator)) do
        nil ->
          []

        name ->
          [
            %{
              creator: name,
              creator_id: blank_to_nil(attr(creator, "id")),
              roles: Enum.map(all(c, ~w(Roles Role)), &String.trim(text(&1)))
            }
          ]
      end
    end)
  end

  defp urls(doc) do
    doc
    |> all(~w(URLs URL))
    |> Enum.map(&%{url: String.trim(text(&1)), is_primary: parse_bool(attr(&1, "primary"))})
    |> Enum.filter(&String.starts_with?(&1.url, ["http://", "https://"]))
  end

  defp prices(doc) do
    doc
    |> all(~w(Prices Price))
    |> Enum.map(&%{amount: parse_decimal(text(&1)), country: String.trim(attr(&1, "country") || "")})
    |> Enum.reject(&(is_nil(&1.amount) or &1.country == ""))
  end

  defp external_ids(doc) do
    doc
    |> all(~w(IDS ID))
    |> Enum.map(
      &%{
        source: String.trim(attr(&1, "source") || ""),
        source_id: String.trim(text(&1)),
        is_primary: parse_bool(attr(&1, "primary"))
      }
    )
    |> Enum.reject(&(&1.source == "" or &1.source_id == ""))
  end

  defp last_modified(nil), do: nil

  defp last_modified(s) do
    case NaiveDateTime.from_iso8601(s) do
      {:ok, dt} -> dt
      _ -> nil
    end
  end

  ## Writing

  @doc """
  Builds MetronInfo XML from a record. Options:

    * `:version` - schema version to write (#{Enum.join(@versions, ", ")}),
      default `#{@latest}`.
    * `:now` - `LastModified` timestamp (default: current UTC time).
  """
  @spec build(Record.t(), keyword()) :: binary()
  def build(record, opts \\ []) do
    version = Keyword.get(opts, :version, @latest)
    unless version in @versions, do: raise(ArgumentError, "unsupported MetronInfo version #{inspect(version)}")
    since? = &(Version.compare(semver(version), semver(&1)) != :lt)
    now = Keyword.get_lazy(opts, :now, fn -> DateTime.utc_now() |> DateTime.truncate(:second) end)
    r = record

    el("MetronInfo", [{"xmlns:xsi", "http://www.w3.org/2001/XMLSchema-instance"}], [
      el("IDS", build_ids(r[:external_ids] || [])),
      build_publisher(r),
      build_series(r, version, since?),
      el("MangaVolume", r[:manga_volume]),
      el("CollectionTitle", r[:collection_title]),
      el("Number", format_number(r[:issue_number])),
      if(since?.("1.1"), do: el("AlternativeNumber", r[:alternative_number])),
      el("Stories", build_stories(r[:title], r[:stories] || [])),
      el("Summary", r[:summary]),
      el("Prices", build_prices(r[:prices] || [])),
      el("CoverDate", r[:cover_date]),
      el("StoreDate", r[:store_date]),
      el("PageCount", non_negative(r[:page_count])),
      el("Notes", r[:notes]),
      el("Genres", Enum.map(r[:genres] || [], &el("Genre", &1))),
      el("Tags", Enum.map(r[:tags] || [], &el("Tag", &1))),
      el("Arcs", Enum.map(r[:arcs] || [], &build_arc/1)),
      el("Characters", build_resources("Character", r[:characters])),
      el("Teams", build_resources("Team", r[:teams])),
      el("Universes", Enum.map(r[:universes] || [], &build_universe/1)),
      el("Locations", build_resources("Location", r[:locations])),
      el("Reprints", build_resources("Reprint", r[:reprints])),
      el("GTIN", [el("ISBN", r[:isbn]), el("UPC", r[:upc])]),
      el("AgeRating", Map.get(@age_ratings, r[:age_rating])),
      if(since?.("1.1"), do: build_community_rating(r)),
      el("URLs", build_urls(r[:urls] || [])),
      el("Credits", build_credits(r[:credits] || [])),
      el("LastModified", now)
    ])
    |> document()
  end

  defp semver(v), do: Version.parse!(v <> ".0")

  # Only schema sources are valid, and at most one may be primary.
  defp build_ids(ids) do
    ids
    |> Enum.map(&%{&1 | source: to_string(&1.source)})
    |> Enum.filter(&(&1.source in @sources))
    |> Enum.uniq_by(& &1.source)
    |> only_one_primary()
    |> Enum.map(&el("ID", [{"source", &1.source}, {"primary", if(&1.is_primary, do: "true")}], &1.source_id))
  end

  defp only_one_primary(items) do
    {items, _} =
      Enum.map_reduce(items, false, fn item, seen ->
        primary = !!item[:is_primary] and not seen
        {Map.put(item, :is_primary, primary), seen or primary}
      end)

    items
  end

  defp build_publisher(%{publisher: name} = r) when is_binary(name) do
    el("Publisher", [el("Name", name), el("Imprint", r[:imprint])])
  end

  defp build_publisher(_), do: nil

  # Series is required; standalones fall back to the book title.
  defp build_series(r, version, since?) do
    status = if r[:series_status] in @statuses, do: r[:series_status]
    end_year = if status != "Ongoing", do: valid_end_year(r[:series_start_year], r[:series_end_year])

    el("Series", [{"lang", lang(r[:language], version)}, {"id", r[:series_source_id]}], [
      el("Name", r[:series] || r[:title]),
      el("SortName", r[:series_sort_name]),
      el("Volume", non_negative(r[:volume])),
      el("Format", if(r[:series_format] in @formats, do: r[:series_format])),
      el("StartYear", r[:series_start_year]),
      if(since?.("1.2"), do: el("EndYear", end_year)),
      if(since?.("1.2"), do: el("Status", status)),
      el("IssueCount", positive(r[:series_issue_count])),
      el("VolumeCount", positive(r[:series_volume_count])),
      el("AlternativeNames", Enum.map(r[:series_alternative_names] || [], &build_alt_name(&1, version))),
      if(since?.("1.2"), do: el("Summary", r[:series_summary]))
    ])
  end

  defp valid_end_year(start, end_year) when is_integer(start) and is_integer(end_year) and end_year < start, do: nil
  defp valid_end_year(_, end_year), do: end_year

  defp build_alt_name(a, version),
    do: el("AlternativeName", [{"lang", lang(a[:lang], version)}, {"id", a[:external_id]}], a.name)

  # Before 1.2 `lang` must be two lowercase letters; 1.2 takes a BCP 47 tag.
  defp lang(nil, _), do: nil

  defp lang(tag, "1.2") do
    if String.match?(tag, ~r/^[a-zA-Z]{2,3}(-[a-zA-Z0-9]{1,8})*$/), do: tag
  end

  defp lang(tag, _) do
    case Regex.run(~r/^([a-zA-Z]{2})(?:-|$)/, tag) do
      [_, code] -> String.downcase(code)
      _ -> nil
    end
  end

  defp build_stories(title, stories) when is_binary(title) and title != "" do
    case Enum.split_with(stories, &(&1.name == title)) do
      {[story | _], rest} -> build_resources("Story", [story | rest])
      {[], rest} -> [el("Story", title) | build_resources("Story", rest)]
    end
  end

  defp build_stories(_, stories), do: build_resources("Story", stories)

  defp build_resources(_tag, nil), do: []
  defp build_resources(tag, items), do: Enum.map(items, &el(tag, [{"id", &1[:external_id]}], &1.name))

  defp build_prices(prices) do
    for %{amount: amount, country: country} <- prices,
        amount != nil,
        is_binary(country),
        country = String.upcase(country),
        String.match?(country, ~r/^[A-Z]{2}$/),
        do: el("Price", [{"country", country}], amount)
  end

  defp build_arc(a),
    do: el("Arc", [{"id", a[:external_id]}], [el("Name", a.name), el("Number", positive(a[:arc_number]))])

  defp build_universe(u),
    do: el("Universe", [{"id", u[:external_id]}], [el("Name", u.name), el("Designation", u[:designation])])

  defp build_community_rating(%{community_rating: rating} = r) when is_number(rating) and rating >= 0 and rating <= 5 do
    el("CommunityRating", [
      el("AverageRating", :erlang.float_to_binary(rating / 1, decimals: 1)),
      el("RatingCount", positive(r[:community_rating_count]))
    ])
  end

  defp build_community_rating(_), do: nil

  defp build_urls(urls) do
    urls
    |> Enum.filter(&String.starts_with?(&1.url, ["http://", "https://"]))
    |> only_one_primary()
    |> Enum.map(&el("URL", [{"primary", if(&1.is_primary, do: "true")}], &1.url))
  end

  defp build_credits(credits) do
    Enum.map(credits, fn c ->
      roles = c.roles |> Enum.map(&role_out/1) |> Enum.uniq()
      el("Credit", [el("Creator", [{"id", c[:creator_id]}], c.creator), el("Roles", Enum.map(roles, &el("Role", &1)))])
    end)
  end

  # Stashix stores the cover role as "Cover Artist"; roles outside the schema
  # enum (e.g. "VP of Sales") are written as Other.
  @doc false
  def role_out(role) do
    case role |> to_string() |> String.trim() |> String.downcase() do
      "cover artist" -> "Cover"
      key -> Map.get(@role_lookup, key, "Other")
    end
  end

  defp format_number(nil), do: nil
  defp format_number(%Decimal{} = d), do: d |> Decimal.normalize() |> Decimal.to_string(:normal)
  defp format_number(n), do: to_string(n)

  defp non_negative(n) when is_integer(n) and n >= 0, do: n
  defp non_negative(_), do: nil

  defp positive(n) when is_integer(n) and n > 0, do: n
  defp positive(_), do: nil
end
