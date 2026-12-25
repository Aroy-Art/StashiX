# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule Stashix.Metadata.Format.XMLTest do
  use ExUnit.Case, async: true

  alias Stashix.Metadata.Format.{ComicInfo, Opf, XML}

  describe "parse_document/1" do
    test "made-up element and attribute names do not create atoms" do
      tag = "x#{System.unique_integer([:positive])}"
      names = for i <- 1..2000, do: "#{tag}_#{i}"
      body = Enum.map_join(names, fn n -> ~s(<#{n} #{n}_a="1">v</#{n}>) end)
      xml = "<ComicInfo><Title>T</Title>#{body}</ComicInfo>"

      assert {:ok, %{title: "T"}} = ComicInfo.parse(xml)
      assert {:ok, _} = Opf.parse("<package><metadata>#{body}</metadata></package>")

      # The names are unique to this run, so none can exist unless parsing made it.
      for n <- names, name <- [n, n <> "_a"] do
        assert_raise ArgumentError, fn -> String.to_existing_atom(name) end
      end
    end

    test "does not resolve external entities" do
      xml = ~s(<?xml version="1.0"?><!DOCTYPE t [<!ENTITY e SYSTEM "file:///etc/passwd">]><t>&e;</t>)

      case XML.parse_document(xml) do
        {:ok, doc} -> refute XML.text(doc) =~ "root:"
        {:error, _} -> :ok
      end
    end

    test "malformed input is an error, not a raise" do
      assert {:error, _} = XML.parse_document("<a><b></a>")
      assert {:error, _} = XML.parse_document("")
    end

    test "reads a BOM and declared Latin-1" do
      assert {:ok, doc} = XML.parse_document(<<0xEF, 0xBB, 0xBF>> <> "<t>ok</t>")
      assert XML.text(doc) == "ok"

      latin1 = ~s(<?xml version="1.0" encoding="ISO-8859-1"?><t>caf) <> <<0xE9>> <> "</t>"
      assert {:ok, doc} = XML.parse_document(latin1)
      assert XML.text(doc) == "café"
    end

    test "tolerates duplicate namespace declarations" do
      xml = ~s(<package xmlns:dc="urn:dc" xmlns:dc="urn:dc"><dc:title>T</dc:title></package>)
      assert {:ok, doc} = XML.parse_document(xml)
      assert doc |> XML.child(XML.local("title")) |> XML.text() == "T"
    end
  end

  describe "queries" do
    setup do
      xml = """
      <root xmlns:opf="urn:opf">
        <a id="1" opf:role="aut">one <b>bold</b> two</a>
        <a id="2"><c>deep</c></a>
        <opf:meta>m</opf:meta>
      </root>
      """

      {:ok, doc} = XML.parse_document(xml)
      %{doc: doc}
    end

    test "exact and local names", %{doc: doc} do
      assert [_, _] = XML.children(doc, "a")
      assert XML.child(doc, "meta") == nil
      assert doc |> XML.child(XML.local("meta")) |> XML.text() == "m"
      assert doc |> XML.child("a") |> XML.attr(XML.local("role")) == "aut"
      assert doc |> XML.child("a") |> XML.attr("role") == nil
    end

    test "paths, search and text", %{doc: doc} do
      assert doc |> XML.at(["a", "c"]) |> XML.text() == "deep"
      assert XML.find(doc, "root") == doc
      assert doc |> XML.find("c") |> XML.text() == "deep"
      assert length(XML.find_all(doc, ["b", "c"])) == 2
      assert doc |> XML.child("a") |> XML.text() == "one  two"
      assert doc |> XML.child("a") |> XML.deep_texts() |> Enum.join() == "one bold two"
    end

    test "nil passes through", %{doc: doc} do
      missing = XML.child(doc, "nope")
      assert XML.text(missing) == nil
      assert XML.attr(missing, "id") == nil
      assert XML.children(missing, "a") == []
      assert XML.at(missing, ["a"]) == nil
    end
  end
end
