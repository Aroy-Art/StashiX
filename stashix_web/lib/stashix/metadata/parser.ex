# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Metadata.Parser do
  @moduledoc """
  Reads metadata for a library file: embedded/sidecar XML (via
  `Stashix.Metadata.Format.MetronInfo` / `Stashix.Metadata.Format.ComicInfo`),
  PDF info, and the file name.

  Precedence inside `parse_comicinfo/1`, highest first (see
  docs/metadata-file-io.md):

    1. `<book name>.MetronInfo.xml` / `<book name>.ComicInfo.xml` sidecars
       next to the file (or an older single `<book name>.xml`)
    2. embedded `MetronInfo.xml` (zip, RAR or 7z; see `Stashix.Metadata.Container`)
    3. embedded `ComicInfo.xml` (or the PDF info dict for `.pdf`)

  Exception: ComicInfo's `Year` beats the year MetronInfo derives from its
  dates, because MetronInfo has no Year element of its own.
  """

  alias Stashix.Metadata.{Container, Sidecar}
  alias Stashix.Metadata.Format.{ComicInfo, MetronInfo}

  @noise_patterns ~w(
    Digital Webrip c2c ctc HQ Retail
    HD 1080p 720p 480p
    FIXED Corrected v2 v3
    f2 f3
    DCP [A-Za-z0-9]+-DCP
  )

  @noise_regex Regex.compile!(
                 "\\s*\\((?:#{Enum.join(@noise_patterns, "|")})\\)\\s*",
                 "i"
               )

  def parse_comicinfo(archive_path) do
    case parse_sidecar(archive_path) do
      nil -> parse_embedded(archive_path)
      sidecar -> merge_records(parse_embedded(archive_path), sidecar)
    end
  end

  # Right side wins field-by-field, but external ids are unioned per source so
  # e.g. a Comic Vine id only present in ComicInfo survives next to MetronInfo's.
  defp merge_records(base, override) do
    ids =
      (List.wrap(override[:external_ids]) ++ List.wrap(base[:external_ids]))
      |> Enum.uniq_by(& &1.source)

    base
    |> Map.merge(override)
    |> maybe_put(:external_ids, if(ids != [], do: ids))
  end

  # `<book name>.MetronInfo.xml` / `.ComicInfo.xml` next to the file (written
  # by metadata write-back for formats we can't embed into) take precedence
  # over embedded data.
  defp parse_sidecar(archive_path) do
    case Sidecar.read(archive_path) do
      xmls when xmls == %{} -> nil
      xmls -> merge_formats(xmls[:comicinfo], xmls[:metroninfo])
    end
  end

  defp parse_embedded(archive_path) do
    case archive_path |> Path.extname() |> String.downcase() do
      ".pdf" -> parse_pdf_metadata(archive_path)
      ext when ext in [".cbz", ".cbr", ".cb7", ".epub"] -> merge_embedded(Container.read_xml(archive_path))
      _ -> parse_ebook(archive_path)
    end
  end

  # Kindle (EXTH) and FictionBook (`<description>`) metadata.
  defp parse_ebook(path) do
    format = Stashix.Media.Formats.format(path)

    cond do
      Stashix.Media.Formats.mobi?(format) -> Stashix.Media.Mobi.metadata(path)
      Stashix.Media.Formats.fb2?(format) -> Stashix.Media.Fb2.metadata(path)
      true -> %{}
    end
  end

  defp merge_embedded(xmls) do
    # A ComicInfo kept from before the last MetronInfo write (ComicInfo
    # write-back off) is stale: it must not bring back values edited since.
    xmls = if Container.stale_comicinfo?(xmls), do: Map.delete(xmls, :comicinfo), else: xmls

    merge_formats(xmls[:comicinfo] && xmls.comicinfo.data, xmls[:metroninfo] && xmls.metroninfo.data)
  end

  defp merge_formats(comic_xml, metron_xml) do
    comic = if comic_xml, do: parse_xml(ComicInfo, comic_xml), else: %{}
    metron = if metron_xml, do: parse_xml(MetronInfo, metron_xml), else: %{}

    # When MetronInfo is present it owns the title — don't let ComicInfo's
    # title bleed through even if MetronInfo has no stories element.
    comic = if metron_xml, do: Map.delete(comic, :title), else: comic

    comic
    |> merge_records(metron)
    |> maybe_put(:year, comic[:year])
  end

  defp parse_xml(format, data) do
    case format.parse(data) do
      {:ok, record} -> record
      {:error, _} -> %{}
    end
  end

  defp parse_pdf_metadata(path) do
    try do
      case System.cmd("pdfinfo", [path], stderr_to_stdout: true) do
        {output, 0} ->
          fields =
            output
            |> String.split("\n", trim: true)
            |> Enum.reduce(%{}, fn line, acc ->
              case String.split(line, ":", parts: 2) do
                [key, value] -> Map.put(acc, String.trim(key), String.trim(value))
                _ -> acc
              end
            end)

          year =
            case Map.get(fields, "CreationDate") do
              nil ->
                nil

              date ->
                Regex.run(~r/(\d{4})/, date)
                |> then(fn
                  [_, y] -> parse_int(y)
                  _ -> nil
                end)
            end

          %{}
          |> maybe_put(:title, Map.get(fields, "Title"))
          |> maybe_put(:page_count, parse_int(Map.get(fields, "Pages")))
          |> maybe_put(:year, year)

        _ ->
          %{}
      end
    rescue
      ErlangError -> %{}
    end
  end

  def parse_filename(filename) do
    # Cover-to-cover also comes as "ctc", and bare before the tags or at the end —
    # "Series 005 ctc", "Series 085 ctc (04-1964)"
    source_format =
      case Regex.run(~r/\((Digital|Webrip|c2c|ctc|Retail|HQ)\)|\s(c2c|ctc)(?=\s*(?:\(|$))/i, filename) do
        nil -> nil
        match -> match |> List.last() |> String.downcase() |> String.replace("ctc", "c2c")
      end

    clean =
      Regex.replace(@noise_regex, filename, " ")
      # A bracketed year is still the year — "Batman 001 [2016]", "Heavy Metal [1977-04]"
      |> then(&Regex.replace(~r/\[(\d{4})(?:-\d{1,2})?\]/, &1, "(\\1)"))
      # Other square-bracket groups are edition/imprint/scanner tags — "Creepshow [Signet] (1982)" —
      # unless title words follow them, as in "The [Redacted] Files"
      |> then(&Regex.replace(~r/\s*\[[^\]]*\]\s*(?=$|[(\[#\d])|^\s*\[[^\]]*\]\s*/, &1, " "))
      |> then(&Regex.replace(~r/\s*\(of\s+\d+\)\s*/i, &1, " "))
      |> then(&Regex.replace(~r/\((\d{1,2})-(\d{4})\)/, &1, "(\\2)"))
      # Whatever trails the year is scanner/release tagging — "(1994)(FB-DCP)(Group)"
      |> then(&Regex.replace(~r/(\(\d{4}\))(?:\s*\([^)]*\))+\s*$/, &1, "\\1"))
      # "Series 021(1994)" — give the issue number room before its paren group
      |> then(&Regex.replace(~r/(\d)\(/, &1, "\\1 ("))
      # Bare page count — "Series 002 36p ctc"
      |> then(&Regex.replace(~r/\s+\d{1,3}p(?=\s|\(|$)/i, &1, ""))
      |> then(&Regex.replace(~r/\s+(?:c2c|ctc)(?=\s*(?:\(|$))/i, &1, ""))
      |> String.trim()

    result = %{}

    # "Issue 6 - Angel of Death (1996)" or "Volume 3 - Killing Angel"
    result =
      case Regex.run(
             ~r/^(Issue|Vol(?:ume)?)\.?\s+(\d+)\s*(?:-|–)\s*(.+?)(?:\s*\((\d{4})\))?\s*$/i,
             clean
           ) do
        [_, kind, num, title | year] ->
          {key, value} =
            if String.downcase(kind) == "issue",
              do: {:issue_number, parse_decimal(num)},
              else: {:volume, parse_int(num)}

          result
          |> Map.put(key, value)
          |> Map.put(:title, String.trim(title))
          |> maybe_put(:year, parse_int(Enum.at(year, 0)))

        nil ->
          result
      end

    # "Series Vol. NN (YEAR)" or "Series Volume N" — e.g. Pariah Vol. 01 (2014), 9-11 Volume 2
    # Lookbehind prevents matching when dash immediately precedes "Vol." (handled by dash-Vol pattern below)
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)(?<![–\-])\s+Vol(?:ume)?\.?\s+(\d{1,4}(?:\.\d+)?)(?:\s+\((\d{4})\))?/i,
               clean
             ) do
          [_, series, volume | rest] ->
            year = Enum.at(rest, 0)

            result
            |> Map.put(:series, String.trim(series))
            |> maybe_put(:year, parse_int(year))
            |> Map.put(:volume, parse_int(volume))

          nil ->
            result
        end
      end

    # "Series NN - Title (Publisher YEAR) ..." e.g. "The Bank 01 - The Waterloo Insider (Cinebook 2025)".
    # Runs before "Series NN (YEAR)": in "The Accelerators 008 - Momentum 02 (2015)" the
    # issue is 008, not the story-arc part number before the year. A year-like number
    # ("Spider-Man 2099 - ...") is part of the series name, not the issue.
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)\s+(?!(?:19|20)\d\d\b)(\d{1,4}(?:\.\d+)?)\s*(?:-|–)\s*(.+?)\s*\([^)]*?(\d{4})[^)]*\)/,
               clean
             ) do
          [_, series, issue, title, year] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:issue_number, parse_decimal(issue))
            |> Map.put(:title, String.trim(title))
            |> Map.put(:year, String.to_integer(year))

          nil ->
            result
        end
      end

    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(~r/^(.+?)\s+(\d{1,4})\s+\((\d{4})\)/i, clean) do
          [_, series, issue, year] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:year, String.to_integer(year))
            |> Map.put(:issue_number, parse_decimal(issue))

          nil ->
            result
        end
      end

    # "Series NN (Publisher-YEAR)" — e.g. Jonny Demon 02 (Dark Horse-1994)
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(~r/^(.+?)\s+(\d{1,4})\s+\([^)]*?(\d{4})[^)]*?\)/, clean) do
          [_, series, issue, year] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:issue_number, parse_decimal(issue))
            |> Map.put(:year, String.to_integer(year))

          nil ->
            result
        end
      end

    # "Series #DATECODE - Vol. NNN[: Subtitle] (YEAR)" — e.g. Heavy Metal
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)\s*(?:-|–)\s*Vol\.?\s+(\d+(?:\.\d+)?)(?:\s*:.*?)?\s*\((\d{4})\)/i,
               clean
             ) do
          [_, series, issue, year] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:year, String.to_integer(year))
            |> Map.put(:issue_number, parse_decimal(issue))

          nil ->
            result
        end
      end

    # "Series - cNN Title (YEAR)" — e.g. Amulet - c01 The Stonekeeper (2008)
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)\s*(?:-|–)\s*[#c](\d{1,4})\s+(.+?)\s*\((\d{4})\)/i,
               clean
             ) do
          [_, series, issue, title, year] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:issue_number, parse_decimal(issue))
            |> Map.put(:title, String.trim(title))
            |> Map.put(:year, String.to_integer(year))

          nil ->
            result
        end
      end

    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)\s*\((\d{4})(?:-\d*)?\)\s*(?:-|–)\s*(?:Chapter|Ch\.?)\s+(\d{1,4})/i,
               clean
             ) do
          [_, series, year, chapter] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:year, String.to_integer(year))
            |> Map.put(:issue_number, parse_decimal(chapter))

          nil ->
            result
        end
      end

    # "Series - cNN - Title" — e.g. AKIRA - c001 - The Highway (no year)
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)\s*(?:-|–)\s*[#c](\d{1,4})\s*(?:-|–)\s*(.+?)\s*$/i,
               clean
             ) do
          [_, series, issue, title] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:issue_number, parse_decimal(issue))
            |> Map.put(:title, String.trim(title))

          nil ->
            result
        end
      end

    # "Series (YEAR) - Issue N" or "Series (YEAR) - Issue N - Title"
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)\s*\((\d{4})(?:-\d*)?\)\s*(?:-|–)\s*(?:Issue|Iss\.?)\s+(\d+(?:\.\d+)?)/i,
               clean
             ) do
          [_, series, year, issue] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:year, String.to_integer(year))
            |> Map.put(:issue_number, parse_decimal(issue))

          nil ->
            result
        end
      end

    # "Series - Title - Issue N" — e.g. "Ghost in the Shell 1.5 - Human Error Processor - Issue 02".
    # An explicit trailing "Issue N" beats a number embedded in the series name.
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)\s*(?:-|–)\s*(?:(.+?)\s*(?:-|–)\s*)?(?:Issue|Iss\.?)\s+(\d+(?:\.\d+)?)(?:\s*\((\d{4})\))?\s*$/i,
               clean
             ) do
          [_, series, title, issue | rest] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:issue_number, parse_decimal(issue))
            |> then(&if(title != "", do: Map.put(&1, :title, String.trim(title)), else: &1))
            |> maybe_put(:year, parse_int(Enum.at(rest, 0)))

          nil ->
            result
        end
      end

    # "Series #NN (YEAR)" — e.g. "Clockwork Angels #06 (2014)"
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(~r/^(.+?)\s+#(\d{1,4})[^(]*\((\d{4})\)/i, clean) do
          [_, series, issue, year] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:issue_number, parse_decimal(issue))
            |> Map.put(:year, String.to_integer(year))

          nil ->
            result
        end
      end

    # "Series NN - Title" — e.g. "Asterix 11 - Asterix and the Chieftains Shield"
    result =
      if map_size(result) > 0 do
        result
      else
        case Regex.run(
               ~r/^(.+?)\s+(\d{1,4}(?:\.\d+)?)\s*(?:-|–)\s*(.+?)\s*$/,
               clean
             ) do
          [_, series, issue, title] ->
            result
            |> Map.put(:series, String.trim(series))
            |> Map.put(:issue_number, parse_decimal(issue))
            |> Map.put(:title, String.trim(title))

          nil ->
            result
        end
      end

    result =
      if map_size(result) > 0 do
        result
      else
        match_filename_fallback(result, clean)
      end

    result = maybe_put(result, :source_format, source_format)

    if not Map.has_key?(result, :title) do
      Map.put_new(result, :title, Map.get(result, :series, clean))
    else
      result
    end
  end

  defp match_filename_fallback(result, clean) do
    # Yearless paren groups are story-arc or scanner tags — e.g.
    # "Dark Horse Comics 008 (Coyote)" — and would hide a trailing issue number.
    stripped = Regex.replace(~r/\s*\((?![^)]*\d{4})[^)]*\)/, clean, "") |> String.trim()

    with nil <- match_year_pattern(result, stripped),
         nil <- match_volume_pattern(result, stripped),
         nil <- match_issue_pattern(result, stripped) do
      Map.put(result, :title, clean)
    end
  end

  defp match_year_pattern(result, clean) do
    with [_, series, year | rest] <-
           Regex.run(~r/^(.+?)\s*\((\d{4})(?:-\d*)?\)\s*(?:v(\d+))?\s*(?:[#c]?(\d{1,4})(?:\.\d+)?)?/, clean) do
      result
      |> Map.put(:series, String.trim(series))
      |> Map.put(:year, String.to_integer(year))
      |> maybe_put(:volume, parse_int(Enum.at(rest, 0)))
      |> maybe_put(:issue_number, parse_decimal(Enum.at(rest, 1)))
    end
  end

  defp match_volume_pattern(result, clean) do
    with [_, series, volume | rest] <- Regex.run(~r/^(.+?)\s+v(\d+)\s+(?:[#c]?(\d{1,4})(?:\.\d+)?)?/i, clean) do
      result
      |> Map.put(:series, String.trim(series))
      |> maybe_put(:volume, parse_int(volume))
      |> maybe_put(:issue_number, parse_decimal(Enum.at(rest, 0)))
    end
  end

  defp match_issue_pattern(result, clean) do
    with [_, series, issue] <- Regex.run(~r/^(.+?)\s+[#c]?(\d{1,4})(?:\.\d+)?$/i, clean) do
      result
      |> Map.put(:series, String.trim(series))
      |> maybe_put(:issue_number, parse_decimal(issue))
    end
  end

  # Old ComicVine/ComicTagger tools stored the series start year in <Volume>.
  # A 4-digit year-shaped value is not a real volume number.
  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, _key, ""), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  @doc "See `Stashix.Metadata.Format.ComicInfo.external_ids/2`."
  defdelegate external_ids_from_comicinfo(urls, notes), to: ComicInfo, as: :external_ids

  defp parse_int(nil), do: nil
  defp parse_int(""), do: nil

  defp parse_int(s) when is_binary(s),
    do: with({n, _} <- Integer.parse(s), do: n)

  defp parse_decimal(nil), do: nil
  defp parse_decimal(""), do: nil

  defp parse_decimal(s) when is_binary(s) do
    case Decimal.parse(s) do
      {d, ""} -> d
      {d, _} -> d
      :error -> nil
    end
  end
end
