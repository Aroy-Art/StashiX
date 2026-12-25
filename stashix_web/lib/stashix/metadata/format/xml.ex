# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Metadata.Format.XML do
  @moduledoc false
  # Shared XML plumbing for the metadata formats.
  #
  # Building: nodes are {name, attrs, children | text}; empty nodes and nil
  # attributes are dropped, so builders can pass every field unconditionally.
  #
  # Parsing: metadata in library files is untrusted, so DTDs/entities are never
  # resolved, and malformed input yields `{:error, _}` instead of raising.
  # Saxy keeps element and attribute names as binaries; xmerl, used before,
  # made every name an atom, so files with many made-up names could fill the
  # atom table over many scans and crash the VM.
  #
  # Parsed nodes are Saxy's simple form, `{name, [{attr, value}], children}`,
  # children being nodes and text binaries. Names keep their prefix
  # (`dc:title`); `local/1` matches on the part after it.

  def document(root) do
    IO.iodata_to_binary([~s(<?xml version="1.0" encoding="UTF-8"?>\n), render(root, 0)])
  end

  def el(name, attrs \\ [], content)

  def el(_name, _attrs, content) when content in [nil, "", []], do: nil

  def el(name, attrs, content) when is_list(content) do
    case Enum.reject(content, &is_nil/1) do
      [] -> nil
      children -> {name, clean_attrs(attrs), children}
    end
  end

  def el(name, attrs, content), do: {name, clean_attrs(attrs), to_text(content)}

  @doc "An element with attributes only (`<Page Image=\"0\"/>`); dropped when it has none."
  def empty_el(name, attrs) do
    case clean_attrs(attrs) do
      [] -> nil
      attrs -> {name, attrs, :empty}
    end
  end

  defp clean_attrs(attrs), do: Enum.reject(attrs, fn {_, v} -> v in [nil, ""] end)

  defp to_text(%Decimal{} = d), do: Decimal.to_string(d, :normal)
  defp to_text(%Date{} = d), do: Date.to_iso8601(d)
  defp to_text(%NaiveDateTime{} = d), do: NaiveDateTime.to_iso8601(d)
  defp to_text(%DateTime{} = d), do: DateTime.to_iso8601(d)
  defp to_text(v) when is_float(v), do: :erlang.float_to_binary(v, decimals: 2)
  defp to_text(v), do: to_string(v)

  defp render({name, attrs, :empty}, depth) do
    [String.duplicate("  ", depth), "<", name, render_attrs(attrs), " />\n"]
  end

  defp render({name, attrs, children}, depth) when is_list(children) do
    pad = String.duplicate("  ", depth)
    [pad, "<", name, render_attrs(attrs), ">\n", Enum.map(children, &render(&1, depth + 1)), pad, "</", name, ">\n"]
  end

  defp render({name, attrs, text}, depth) do
    [String.duplicate("  ", depth), "<", name, render_attrs(attrs), ">", escape(text), "</", name, ">\n"]
  end

  defp render_attrs(attrs), do: Enum.map(attrs, fn {k, v} -> [" ", to_string(k), "=\"", escape(to_text(v)), "\""] end)

  def escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    # Strip characters not allowed in XML 1.0
    |> String.replace(~r/[\x00-\x08\x0B\x0C\x0E-\x1F]/u, "")
  end

  @doc "Parses untrusted XML to its root element. `{:ok, node}` or `{:error, reason}`, never raises."
  def parse_document(data) when is_binary(data) do
    case Saxy.SimpleForm.parse_string(to_utf8(data), expand_entity: :keep) do
      {:ok, root} -> {:ok, root}
      {:error, reason} -> {:error, reason}
    end
  rescue
    e -> {:error, e}
  catch
    :exit, reason -> {:error, reason}
  end

  # Saxy reads UTF-8 only, and refuses a declaration naming anything else.
  # Strip a BOM; convert the Latin-1 family, which xmerl used to read; and
  # declare UTF-8 for text that already is.
  @xml_decl ~r/\A(<\?xml[^>]*encoding\s*=\s*["'])([^"']+)(["'])/i
  @latin1 ["iso-8859-1", "latin1", "windows-1252"]

  defp to_utf8(<<0xEF, 0xBB, 0xBF, rest::binary>>), do: to_utf8(rest)

  defp to_utf8(data) do
    case Regex.run(@xml_decl, data, capture: :all_but_first) do
      [_, enc, _] ->
        enc = String.downcase(enc)

        cond do
          enc in ["utf-8", "utf8"] -> data
          String.valid?(data) -> declare_utf8(data)
          enc in @latin1 -> data |> :unicode.characters_to_binary(:latin1) |> declare_utf8()
          true -> data
        end

      _ ->
        data
    end
  end

  defp declare_utf8(data), do: Regex.replace(@xml_decl, data, "\\1UTF-8\\3", global: false)

  ## Querying parsed nodes

  @doc """
  A name matcher: a binary matches the whole name, prefix included;
  `local(name)` matches the part after any prefix (XPath's `local-name()`);
  a list of matchers matches when any of them does.
  """
  def local(name), do: {:local, name}

  @doc "The node's name."
  def name({name, _, _}), do: name

  @doc "The child elements matching `matcher`, in order."
  def children(nil, _matcher), do: []
  def children({_, _, content}, matcher), do: for({n, _, _} = el <- content, matches?(n, matcher), do: el)

  @doc "The first child element matching `matcher`, or nil."
  def child(node, matcher), do: node |> children(matcher) |> List.first()

  @doc "The elements reached by following `path`, a list of matchers, from `node`."
  def all(nil, _path), do: []
  def all(node, []), do: [node]
  def all(node, [m | rest]), do: node |> children(m) |> Enum.flat_map(&all(&1, rest))

  @doc "The first element reached by `path`, or nil."
  def at(node, path), do: node |> all(path) |> List.first()

  @doc "The first element matching `matcher` in document order, `node` itself included (XPath `//`)."
  def find(nil, _matcher), do: nil

  def find({n, _, content} = node, matcher) do
    if matches?(n, matcher), do: node, else: Enum.find_value(content, &(is_tuple(&1) && find(&1, matcher)))
  end

  @doc "Every element matching `matcher` below `node`, in document order (XPath `//`)."
  def find_all(nil, _matcher), do: []

  def find_all({_, _, content}, matcher) do
    Enum.flat_map(content, fn
      {n, _, _} = el -> if(matches?(n, matcher), do: [el], else: []) ++ find_all(el, matcher)
      _ -> []
    end)
  end

  @doc "An attribute's value, or nil. Takes a matcher like `children/2`."
  def attr(nil, _matcher), do: nil
  def attr({_, attrs, _}, matcher), do: Enum.find_value(attrs, fn {k, v} -> matches?(k, matcher) && v end)

  @doc "The node's own text (XPath `text()`), or nil for no node."
  def text(nil), do: nil
  def text({_, _, content}), do: for(t <- content, is_binary(t), into: "", do: t)

  @doc "The text of the node and everything below it, piece by piece (XPath `.//text()`)."
  def deep_texts(nil), do: []
  def deep_texts({_, _, content}), do: Enum.flat_map(content, &if(is_binary(&1), do: [&1], else: deep_texts(&1)))

  defp matches?(name, {:local, local}), do: local_name(name) == local
  defp matches?(name, matchers) when is_list(matchers), do: Enum.any?(matchers, &matches?(name, &1))
  defp matches?(name, name), do: true
  defp matches?(_, _), do: false

  defp local_name(name) do
    case :binary.split(name, ":") do
      [_, local] -> local
      [local] -> local
    end
  end

  ## Value helpers shared by the format readers

  def blank_to_nil(nil), do: nil

  def blank_to_nil(s) when is_binary(s) do
    case String.trim(s) do
      "" -> nil
      t -> t
    end
  end

  def parse_int(s) do
    with s when is_binary(s) <- blank_to_nil(s),
         {n, _} <- Integer.parse(s) do
      n
    else
      _ -> nil
    end
  end

  def parse_decimal(s) do
    with s when is_binary(s) <- blank_to_nil(s),
         {d, _} <- Decimal.parse(s) do
      d
    else
      _ -> nil
    end
  end

  def parse_float(s) do
    with s when is_binary(s) <- blank_to_nil(s),
         {f, _} <- Float.parse(s) do
      f
    else
      _ -> nil
    end
  end

  def parse_date(s) do
    with s when is_binary(s) <- blank_to_nil(s),
         {:ok, d} <- Date.from_iso8601(s) do
      d
    else
      _ -> nil
    end
  end

  def parse_bool(s), do: s |> blank_to_nil() |> then(&(&1 in ["true", "1"]))

  @doc "Puts `value` unless it is nil, blank or an empty list."
  def put(map, _key, nil), do: map
  def put(map, _key, ""), do: map
  def put(map, _key, []), do: map
  def put(map, key, value), do: Map.put(map, key, value)
end
