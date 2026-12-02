# SPDX-FileCopyrightText: 2026 Aroy <me@aroy-art.com> & Contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

defmodule StashixWeb.Schemas do
  alias OpenApiSpex.Schema

  defmodule Error do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Error",
      type: :object,
      properties: %{
        error: %Schema{type: :string}
      }
    })
  end

  defmodule ValidationErrors do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "ValidationErrors",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          additionalProperties: %Schema{type: :array, items: %Schema{type: :string}}
        }
      }
    })
  end

  defmodule User do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "User",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        email: %Schema{type: :string, format: :email},
        username: %Schema{type: :string},
        display_name: %Schema{type: :string, nullable: true},
        role: %Schema{type: :string, enum: ["admin", "user"]},
        birth_date: %Schema{type: :string, format: :date, nullable: true},
        inserted_at: %Schema{type: :string, format: :"date-time", nullable: true}
      },
      required: [:id, :email, :username, :role]
    })
  end

  defmodule LoginRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "LoginRequest",
      type: :object,
      properties: %{
        login: %Schema{type: :string, description: "Email address or username"},
        password: %Schema{type: :string, format: :password}
      },
      required: [:login, :password]
    })
  end

  defmodule RefreshRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "RefreshRequest",
      type: :object,
      properties: %{
        refresh_token: %Schema{type: :string}
      },
      required: [:refresh_token]
    })
  end

  defmodule AuthResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "AuthResponse",
      type: :object,
      properties: %{
        access_token: %Schema{type: :string},
        refresh_token: %Schema{type: :string},
        user: StashixWeb.Schemas.User
      },
      required: [:access_token, :refresh_token, :user]
    })
  end

  defmodule SetupStatusResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "SetupStatusResponse",
      type: :object,
      properties: %{
        needs_setup: %Schema{type: :boolean}
      },
      required: [:needs_setup]
    })
  end

  defmodule SetupRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "SetupRequest",
      type: :object,
      properties: %{
        email: %Schema{type: :string, format: :email},
        username: %Schema{type: :string},
        password: %Schema{type: :string, format: :password}
      },
      required: [:email, :username, :password]
    })
  end

  defmodule Library do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Library",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        name: %Schema{type: :string},
        kind: %Schema{type: :string, enum: ["comics", "books"]},
        source: %Schema{
          type: :string,
          enum: ["folders", "calibre"],
          description: "Where books come from: a folder scan, or a Calibre metadata.db at the root"
        },
        root_path: %Schema{type: :string, description: "Admins only"},
        book_count: %Schema{type: :integer},
        series_count: %Schema{type: :integer},
        inserted_at: %Schema{type: :string, format: :"date-time"}
      },
      required: [:id, :name]
    })
  end

  defmodule LibraryDetail do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "LibraryDetail",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        name: %Schema{type: :string},
        kind: %Schema{type: :string, enum: ["comics", "books"]},
        source: %Schema{
          type: :string,
          enum: ["folders", "calibre"],
          description: "Where books come from: a folder scan, or a Calibre metadata.db at the root"
        },
        root_path: %Schema{type: :string, description: "Admins only"},
        standalone_folders: %Schema{type: :boolean},
        book_count: %Schema{type: :integer},
        series_count: %Schema{type: :integer},
        inserted_at: %Schema{type: :string, format: :"date-time"}
      },
      required: [:id, :name]
    })
  end

  defmodule LibraryRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "LibraryRequest",
      type: :object,
      properties: %{
        name: %Schema{type: :string},
        root_path: %Schema{type: :string},
        kind: %Schema{type: :string, enum: ["comics", "books"], default: "comics"},
        source: %Schema{type: :string, enum: ["folders", "calibre"], default: "folders"},
        standalone_folders: %Schema{type: :boolean}
      },
      required: [:name, :root_path]
    })
  end

  defmodule Credit do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Credit",
      description: "One creator in one role on a book.",
      type: :object,
      properties: %{
        creator_id: %Schema{type: :string, format: :uuid},
        name: %Schema{type: :string},
        role: %Schema{type: :string, description: ~s(Detailed role, e.g. "Penciller" or "Cover Artist")},
        role_group: %Schema{
          type: :string,
          enum: ~w(Writer Artist Colorist Letterer Cover Editor Translator Other),
          description: "Heading the role falls under"
        }
      },
      required: [:creator_id, :name, :role, :role_group]
    })
  end

  defmodule CreatorWorks do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "CreatorWorks",
      type: :object,
      properties: %{
        creator: %Schema{
          type: :object,
          properties: %{id: %Schema{type: :string, format: :uuid}, name: %Schema{type: :string}}
        },
        book_count: %Schema{type: :integer, description: "Distinct books credited, across all roles"},
        first_year: %Schema{type: :integer, nullable: true},
        last_year: %Schema{type: :integer, nullable: true},
        groups: %Schema{
          type: :array,
          description: "Role groups with at least one credit, in display order",
          items: %Schema{
            type: :object,
            properties: %{
              role_group: %Schema{type: :string},
              book_count: %Schema{type: :integer},
              works: %Schema{
                type: :array,
                description: "One entry per series, or per book outside a series; most books first",
                items: %Schema{
                  type: :object,
                  properties: %{
                    series_id: %Schema{type: :string, format: :uuid, nullable: true},
                    book_id: %Schema{
                      type: :string,
                      format: :uuid,
                      nullable: true,
                      description: "Set when not in a series"
                    },
                    name: %Schema{type: :string},
                    book_count: %Schema{type: :integer, description: "Books in this series with the credit"},
                    first_year: %Schema{type: :integer, nullable: true},
                    last_year: %Schema{type: :integer, nullable: true},
                    roles: %Schema{type: :array, items: %Schema{type: :string}}
                  }
                }
              }
            }
          }
        }
      },
      required: [:creator, :book_count, :groups]
    })
  end

  defmodule Book do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Book",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        title: %Schema{type: :string},
        path: %Schema{type: :string},
        format: %Schema{type: :string, enum: Enum.map(Stashix.Media.Formats.all(), &to_string/1)},
        issue_number: %Schema{type: :number, nullable: true},
        volume: %Schema{type: :integer, nullable: true},
        year: %Schema{type: :integer, nullable: true},
        page_count: %Schema{type: :integer, nullable: true},
        language: %Schema{type: :string, nullable: true},
        summary: %Schema{type: :string, nullable: true},
        age_rating: %Schema{type: :string, nullable: true},
        type: %Schema{type: :string, nullable: true},
        file_size: %Schema{type: :integer, nullable: true},
        series_id: %Schema{type: :string, format: :uuid, nullable: true},
        library_id: %Schema{type: :string, format: :uuid},
        has_cover: %Schema{type: :boolean},
        credits: %Schema{type: :array, items: StashixWeb.Schemas.Credit},
        inserted_at: %Schema{type: :string, format: :"date-time"}
      },
      required: [:id, :title, :format, :library_id]
    })
  end

  defmodule BookSummary do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "BookSummary",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        title: %Schema{type: :string},
        issue_number: %Schema{type: :number, nullable: true},
        volume: %Schema{type: :integer, nullable: true},
        format: %Schema{type: :string},
        page_count: %Schema{type: :integer, nullable: true}
      },
      required: [:id, :title, :format]
    })
  end

  defmodule Series do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Series",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        name: %Schema{type: :string},
        sort_name: %Schema{type: :string, nullable: true},
        volume: %Schema{type: :integer, nullable: true},
        language: %Schema{type: :string, nullable: true},
        format: %Schema{type: :string, nullable: true},
        issue_count: %Schema{type: :integer, nullable: true},
        ongoing: %Schema{type: :boolean, nullable: true},
        adult: %Schema{type: :boolean},
        library_id: %Schema{type: :string, format: :uuid},
        inserted_at: %Schema{type: :string, format: :"date-time"}
      },
      required: [:id, :name, :library_id]
    })
  end

  defmodule Cover do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Cover",
      description: "One cover image of a book or series",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        source: %Schema{
          type: :string,
          enum: ~w(sidecar calibre embedded folder),
          description:
            "sidecar: an image next to the book file; calibre: Calibre's cover.jpg; " <>
              "embedded: taken from the book file; folder: a series folder image"
        },
        variant: %Schema{type: :integer, description: "0 for the base file, N for a numbered variant (cover-2.jpg)"},
        main: %Schema{type: :boolean, description: "The cover shown everywhere"},
        pinned: %Schema{type: :boolean, description: "An admin chose it as main"},
        blurhash: %Schema{type: :string, nullable: true},
        url: %Schema{type: :string, description: "Image URL; takes s= and w= like the main cover's"}
      },
      required: [:id, :source, :variant, :main, :pinned, :url]
    })
  end

  defmodule CoverList do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "CoverList",
      type: :object,
      properties: %{covers: %Schema{type: :array, items: StashixWeb.Schemas.Cover}},
      required: [:covers]
    })
  end

  defmodule SeriesDetail do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "SeriesDetail",
      type: :object,
      properties: %{
        series: StashixWeb.Schemas.Series,
        books: %Schema{type: :array, items: StashixWeb.Schemas.BookSummary}
      },
      required: [:series, :books]
    })
  end

  defmodule Task do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Task",
      type: :object,
      properties: %{
        id: %Schema{type: :string},
        type: %Schema{type: :string},
        status: %Schema{type: :string},
        library_id: %Schema{type: :string, format: :uuid, nullable: true},
        started_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    })
  end

  defmodule SearchResult do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "SearchResult",
      type: :object,
      properties: %{
        query: %Schema{type: :string},
        count: %Schema{type: :integer},
        results: %Schema{
          type: :array,
          items: %Schema{
            type: :object,
            properties: %{
              id: %Schema{type: :string, format: :uuid},
              title: %Schema{type: :string},
              format: %Schema{type: :string},
              issue_number: %Schema{type: :number, nullable: true},
              series_id: %Schema{type: :string, format: :uuid, nullable: true},
              library_id: %Schema{type: :string, format: :uuid},
              year: %Schema{type: :integer, nullable: true},
              credits: %Schema{type: :array, items: StashixWeb.Schemas.Credit}
            }
          }
        }
      },
      required: [:query, :count, :results]
    })
  end

  defmodule PagesResponse do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "PagesResponse",
      type: :object,
      properties: %{
        pages: %Schema{type: :array, items: %Schema{type: :string}},
        count: %Schema{type: :integer}
      },
      required: [:pages, :count]
    })
  end

  defmodule ProgressRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "ProgressRequest",
      type: :object,
      properties: %{
        page: %Schema{type: :integer, minimum: 0},
        progression: %Schema{type: :number, minimum: 0, maximum: 1},
        locator: %Schema{type: :object, nullable: true}
      },
      required: [:page]
    })
  end

  defmodule Progress do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Progress",
      type: :object,
      properties: %{
        page: %Schema{type: :integer, description: "Page index; EPUB: foliate-js location"},
        progression: %Schema{type: :number, description: "Share of the book read, 0..1"},
        locator: %Schema{
          type: :object,
          nullable: true,
          description: "Where exactly: type (image | pdf | epub | mobi | fb2), page, cfi, href, progression"
        },
        updated_at: %Schema{type: :string, format: :"date-time", nullable: true}
      }
    })
  end

  defmodule PermissionsRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "PermissionsRequest",
      type: :object,
      properties: %{
        library_id: %Schema{type: :string, format: :uuid},
        can_read: %Schema{type: :boolean},
        max_age_rating: %Schema{type: :string, nullable: true},
        hide_unrated: %Schema{
          type: :boolean,
          description: "Hide unrated books when max_age_rating sets a limit (default false)"
        },
        can_download: %Schema{type: :boolean, description: "Allow downloading book files (default false)"}
      }
    })
  end

  defmodule Collection do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "Collection",
      description: "A user's collection of books and whole series. Counts are what the caller may read.",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        name: %Schema{type: :string},
        description: %Schema{type: :string, nullable: true},
        shared: %Schema{type: :boolean, description: "Others see it, read-only"},
        own: %Schema{type: :boolean, description: "The caller owns (and may edit) it"},
        owner: %Schema{type: :string, description: "Owner's user name"},
        default_sort: %Schema{type: :string, enum: ["position", "title", "year", "added"]},
        book_count: %Schema{type: :integer},
        cover_book_id: %Schema{
          type: :string,
          format: :uuid,
          nullable: true,
          description: "Picked cover book, when the caller may see it; else the first books stand for it"
        },
        inserted_at: %Schema{type: :string, format: :"date-time"},
        updated_at: %Schema{type: :string, format: :"date-time"}
      },
      required: [:id, :name, :shared, :own, :owner, :default_sort, :book_count]
    })
  end

  defmodule CollectionEntry do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "CollectionEntry",
      description: "One place in a collection: a book, or a whole series (its books now and later).",
      type: :object,
      properties: %{
        id: %Schema{type: :string, format: :uuid},
        type: %Schema{type: :string, enum: ["book", "series"]},
        position: %Schema{type: :integer},
        book: %Schema{allOf: [StashixWeb.Schemas.BookSummary], nullable: true},
        series: %Schema{allOf: [StashixWeb.Schemas.Series], nullable: true}
      },
      required: [:id, :type, :position]
    })
  end

  defmodule CollectionDetail do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "CollectionDetail",
      type: :object,
      properties: %{
        collection: StashixWeb.Schemas.Collection,
        entries: %Schema{type: :array, items: StashixWeb.Schemas.CollectionEntry}
      },
      required: [:collection, :entries]
    })
  end

  defmodule CollectionRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "CollectionRequest",
      type: :object,
      properties: %{
        name: %Schema{type: :string, maxLength: 120},
        description: %Schema{type: :string, nullable: true, maxLength: 4000},
        shared: %Schema{type: :boolean},
        default_sort: %Schema{type: :string, enum: ["position", "title", "year", "added"]},
        cover_book_id: %Schema{
          type: :string,
          format: :uuid,
          nullable: true,
          description: "Update only: a book to stand for the collection, or null for the first books"
        }
      }
    })
  end

  defmodule CollectionEntryRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "CollectionEntryRequest",
      description: "Give `book_id` or `series_id`.",
      type: :object,
      properties: %{
        book_id: %Schema{type: :string, format: :uuid},
        series_id: %Schema{type: :string, format: :uuid}
      }
    })
  end

  defmodule CollectionMoveRequest do
    require OpenApiSpex

    OpenApiSpex.schema(%{
      title: "CollectionMoveRequest",
      type: :object,
      properties: %{index: %Schema{type: :integer, minimum: 0, description: "New place among the entries, from 0"}},
      required: [:index]
    })
  end
end
