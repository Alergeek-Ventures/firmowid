defmodule FirmowidWeb.Landing.Utilities.Guides do
  @moduledoc """
  Public guide articles, feature pages, help articles and monthly news compiled from
  Markdown files in `priv/guides` (`/poradnik`), `priv/guides/funkcje` (`/funkcje`),
  `priv/guides/pomoc` (`/pomoc`) and `priv/guides/blog` (`/blog`).

  A guide lists in `read_next` the slugs of the guides on the closest topics, the
  closest first, for the list under it (see `read_next/2`).

  Each file starts with YAML front matter (`title`, `description`, `published`,
  `updated` and, for guides and help articles, `category`; guides may add
  `product_top` with a `heading` and a `text`, the box after the first section
  written for the guide's own question; feature pages may add
  `landing` with `kicker`, `note`, `facts`, `cta`, a `label` and an `href` for a
  page whose first hero button leads outside Firmowid, `match`, the transfers paired with
  invoices drawn in the hero, `confirm`, the request and the invoice window drawn
  there, `split`, the bar showing where each 100 zł of
  revenue went, and `timer`, the running timer with the month's
  hours by project drawn there, for their landing layout); the file name is the
  URL slug. Guide categories, in display order, and the guide index heading and
  introduction are in `priv/guides/categories.yml` and `priv/guides/index.yml`;
  the help index heading, introduction and categories are in
  `priv/guides/pomoc/index.yml`, and the news index heading and introduction in
  `priv/guides/blog/index.yml`. Images in the body get their dimensions
  and lazy loading. The Markdown steps (Firmowid
  rows, FAQ) live in `FirmowidWeb.Landing.Utilities.GuideMarkdown`.

  A page appears on its `published` date in Poland, without a new deploy: until then
  it is missing from the lists and the sitemap, and its address returns 404. In
  development every page shows, so a scheduled page can be previewed. The news index
  and the links to it appear with the first news entry (see `news?/0`).
  """

  alias Firmowid.LocalDate
  alias FirmowidWeb.Landing.Utilities.GuideMarkdown

  @type category :: %{
          slug: String.t(),
          name: String.t(),
          description: String.t(),
          product: product() | nil
        }

  @type product :: %{
          heading: String.t(),
          text: String.t(),
          link_path: String.t(),
          link_label: String.t()
        }

  @type section :: :guide | :feature | :help | :news

  @type crumb :: %{name: String.t(), path: String.t()}

  @type guide :: %{
          slug: String.t(),
          section: section(),
          path: String.t(),
          breadcrumbs: [crumb()],
          title: String.t(),
          meta_title: String.t(),
          description: String.t(),
          published: Date.t(),
          updated: Date.t(),
          category: category() | nil,
          read_next: [String.t()],
          html: String.t(),
          faq: [GuideMarkdown.faq_entry()],
          product_top: %{heading: String.t(), text: String.t()} | nil,
          layout: GuideMarkdown.feature_layout() | nil,
          landing: landing() | nil
        }

  @type landing :: %{
          kicker: String.t() | nil,
          note: String.t() | nil,
          author: :stanislaw | :franek,
          quote_before_faq?: boolean(),
          wide_sections?: boolean(),
          facts: [%{label: String.t(), value: String.t()}],
          cta: %{label: String.t(), href: String.t()} | nil,
          confirm:
            %{
              prompt: String.t(),
              number: String.t(),
              buyer: String.t(),
              items: [%{name: String.t(), amount: String.t()}],
              total: String.t(),
              status: String.t()
            }
            | nil,
          match: [
            %{
              payer: String.t(),
              date: String.t(),
              amount: String.t(),
              invoice: String.t(),
              status: String.t(),
              suggested?: boolean()
            }
          ],
          timer:
            %{
              title: String.t(),
              project: String.t(),
              hours: non_neg_integer(),
              minutes: non_neg_integer(),
              seconds: non_neg_integer(),
              month: String.t(),
              total: String.t(),
              projects: [%{name: String.t(), hours: String.t(), share: pos_integer()}]
            }
            | nil,
          split:
            %{
              period: String.t(),
              left: pos_integer(),
              costs: [%{name: String.t(), share: pos_integer()}]
            }
            | nil
        }

  @guides_dir Application.app_dir(:firmowid, "priv/guides")
  @static_dir Application.app_dir(:firmowid, "priv/static")
  @categories_path Path.join(@guides_dir, "categories.yml")
  @index_path Path.join(@guides_dir, "index.yml")
  @help_index_path Path.join(@guides_dir, "pomoc/index.yml")
  @features_index_path Path.join(@guides_dir, "funkcje/index.yml")
  @news_index_path Path.join(@guides_dir, "blog/index.yml")
  @patterns ["*.md", "funkcje/*.md", "pomoc/*.md", "blog/*.md"]
  @paths Enum.flat_map(@patterns, &(@guides_dir |> Path.join(&1) |> Path.wildcard()))

  @external_resource @categories_path
  @external_resource @index_path
  @external_resource @help_index_path
  @external_resource @features_index_path
  @external_resource @news_index_path

  for path <- @paths do
    @external_resource path
  end

  # Recompile when a guide is added or removed, not only when one changes.
  def __mix_recompile__?, do: Enum.flat_map(@patterns, &(@guides_dir |> Path.join(&1) |> Path.wildcard())) != @paths

  @index_page @index_path
              |> YamlElixir.read_from_file!()
              |> then(
                &%{
                  heading: Map.fetch!(&1, "heading"),
                  intro: Map.fetch!(&1, "intro"),
                  read_next: Map.fetch!(&1, "read_next"),
                  product_register: Map.fetch!(&1, "product_register")
                }
              )

  to_category = fn category ->
    %{
      slug: Map.fetch!(category, "slug"),
      name: Map.fetch!(category, "name"),
      description: Map.fetch!(category, "description"),
      product:
        case Map.get(category, "product") do
          nil ->
            nil

          product ->
            %{
              heading: Map.fetch!(product, "heading"),
              text: Map.fetch!(product, "text"),
              link_path: Map.fetch!(product, "link_path"),
              link_label: Map.fetch!(product, "link_label")
            }
        end
    }
  end

  @categories @categories_path |> YamlElixir.read_from_file!() |> Enum.map(to_category)

  to_index_page = fn index ->
    %{
      heading: Map.fetch!(index, "heading"),
      intro: Map.fetch!(index, "intro"),
      title: Map.fetch!(index, "title"),
      description: Map.fetch!(index, "description")
    }
  end

  help_index = YamlElixir.read_from_file!(@help_index_path)
  news_index = YamlElixir.read_from_file!(@news_index_path)

  @help_index_page to_index_page.(help_index)
  @news_index_page to_index_page.(news_index)

  @help_categories help_index |> Map.fetch!("categories") |> Enum.map(to_category)

  features_index = YamlElixir.read_from_file!(@features_index_path)

  @feature_link_label Map.fetch!(features_index, "link_label")
  @features_description Map.fetch!(features_index, "description")
  @features_more_heading Map.fetch!(features_index, "more_heading")

  hub = Map.fetch!(features_index, "hub")

  to_hub_item = fn item ->
    %{
      name: Map.fetch!(item, "name"),
      text: Map.fetch!(item, "text"),
      href: Map.fetch!(item, "href"),
      icon: Map.fetch!(item, "icon"),
      feature: item |> Map.get("feature") |> then(&(&1 && String.to_atom(&1)))
    }
  end

  @features_hub %{
    title: Map.fetch!(hub, "title"),
    kicker: Map.fetch!(hub, "kicker"),
    heading: Map.fetch!(hub, "heading"),
    intro: Map.fetch!(hub, "intro"),
    summary: Map.fetch!(hub, "summary"),
    plan_labels:
      hub
      |> Map.fetch!("plan_labels")
      |> Map.new(fn {plan, label} -> {String.to_atom(plan), label} end),
    nav_label: Map.fetch!(hub, "nav_label"),
    count_labels:
      hub
      |> Map.fetch!("count_labels")
      |> Map.new(fn {form, label} -> {String.to_atom(form), label} end),
    groups:
      hub
      |> Map.fetch!("groups")
      |> Enum.map(fn group ->
        %{
          id: Map.fetch!(group, "id"),
          name: Map.fetch!(group, "name"),
          heading: Map.fetch!(group, "heading"),
          icon: Map.fetch!(group, "icon"),
          text: Map.fetch!(group, "text"),
          items: group |> Map.fetch!("items") |> Enum.map(to_hub_item)
        }
      end),
    limits_heading: Map.fetch!(hub, "limits_heading"),
    limits: Map.fetch!(hub, "limits"),
    faq_heading: Map.fetch!(hub, "faq_heading"),
    faqs:
      hub
      |> Map.fetch!("faqs")
      |> Enum.map(&%{question: Map.fetch!(&1, "question"), answer: Map.fetch!(&1, "answer")})
  }

  @feature_page features_index
                |> Map.fetch!("page")
                |> Map.new(fn {key, value} -> {String.to_atom(key), value} end)

  # Section, URL prefix, breadcrumb root and categories of each directory.
  @sections %{
    "guides" => {:guide, "/poradnik", "Poradnik", @categories},
    "funkcje" => {:feature, "/funkcje", "Funkcje", []},
    "pomoc" => {:help, "/pomoc", Map.fetch!(help_index, "heading"), @help_categories},
    "blog" => {:news, "/blog", Map.fetch!(news_index, "breadcrumb"), []}
  }

  @guides @paths
          |> Enum.map(fn path ->
            [_, front_matter, body] = Regex.run(~r/\A---\n(.*?)\n---\n(.*)\z/s, File.read!(path))
            meta = YamlElixir.read_from_string!(front_matter)
            slug = Path.basename(path, ".md")

            {section, root, root_name, categories} =
              Map.fetch!(@sections, path |> Path.dirname() |> Path.basename())

            category =
              if categories != [] do
                category_slug = Map.fetch!(meta, "category")

                Enum.find(categories, &(&1.slug == category_slug)) ||
                  raise("#{path}: unknown category #{inspect(category_slug)}")
              end

            dimensions = fn static_path ->
              # Read the bytes so libvips cannot serve dimensions cached from an earlier version of the file.
              image =
                @static_dir |> Path.join(static_path) |> File.read!() |> Image.from_binary!()

              {Image.width(image), Image.height(image)}
            end

            html =
              body
              |> MDEx.to_html!(
                extension: [table: true, tasklist: true, strikethrough: true, autolink: true],
                render: [unsafe: false]
              )
              |> then(
                &Regex.replace(~r/<img src="(\/images\/guides\/[^"]+)"/, &1, fn _, src ->
                  {width, height} = dimensions.(src)

                  ~s(<img src="#{src}" width="#{width}" height="#{height}" loading="lazy" decoding="async")
                end)
              )
              |> GuideMarkdown.mark_firmowid_rows()

            title = Map.fetch!(meta, "title")

            # Who signs the quote under the hero; pages without `author` are signed by Stanisław.
            quote_author = fn
              nil -> :stanislaw
              "franek" -> :franek
            end

            landing = fn landing ->
              facts =
                Enum.map(
                  landing["facts"] || [],
                  &%{label: Map.fetch!(&1, "label"), value: Map.fetch!(&1, "value")}
                )

              cta =
                if cta = landing["cta"] do
                  %{label: Map.fetch!(cta, "label"), href: Map.fetch!(cta, "href")}
                end

              confirm =
                if confirm = landing["confirm"] do
                  %{
                    prompt: Map.fetch!(confirm, "prompt"),
                    number: Map.fetch!(confirm, "number"),
                    buyer: Map.fetch!(confirm, "buyer"),
                    items:
                      Enum.map(
                        Map.fetch!(confirm, "items"),
                        &%{name: Map.fetch!(&1, "name"), amount: Map.fetch!(&1, "amount")}
                      ),
                    total: Map.fetch!(confirm, "total"),
                    status: Map.fetch!(confirm, "status")
                  }
                end

              match =
                Enum.map(
                  landing["match"] || [],
                  &%{
                    payer: Map.fetch!(&1, "payer"),
                    date: Map.fetch!(&1, "date"),
                    amount: Map.fetch!(&1, "amount"),
                    invoice: Map.fetch!(&1, "invoice"),
                    status: Map.fetch!(&1, "status"),
                    suggested?: &1["suggested"] == true
                  }
                )

              timer =
                if timer = landing["timer"] do
                  %{
                    title: Map.fetch!(timer, "title"),
                    project: Map.fetch!(timer, "project"),
                    hours: Map.fetch!(timer, "hours"),
                    minutes: Map.fetch!(timer, "minutes"),
                    seconds: Map.fetch!(timer, "seconds"),
                    month: Map.fetch!(timer, "month"),
                    total: Map.fetch!(timer, "total"),
                    projects:
                      Enum.map(
                        Map.fetch!(timer, "projects"),
                        &%{
                          name: Map.fetch!(&1, "name"),
                          hours: Map.fetch!(&1, "hours"),
                          share: Map.fetch!(&1, "share")
                        }
                      )
                  }
                end

              split =
                if split = landing["split"] do
                  %{
                    period: Map.fetch!(split, "period"),
                    left: Map.fetch!(split, "left"),
                    costs:
                      Enum.map(
                        Map.fetch!(split, "costs"),
                        &%{name: Map.fetch!(&1, "name"), share: Map.fetch!(&1, "share")}
                      )
                  }
                end

              %{
                kicker: landing["kicker"],
                note: landing["note"],
                author: quote_author.(landing["author"]),
                # `quote: "faq"` moves the quoted introduction from under the hero to above the questions.
                quote_before_faq?: landing["quote"] == "faq",
                # `sections: "wide"` puts every heading above its section, as on /ksef.
                wide_sections?: landing["sections"] == "wide",
                facts: facts,
                cta: cta,
                confirm: confirm,
                match: match,
                timer: timer,
                split: split
              }
            end

            %{
              slug: slug,
              section: section,
              # A page may set its own address, such as `/open-source`, outside its section.
              path: Map.get(meta, "path", "#{root}/#{slug}"),
              breadcrumbs:
                [%{name: root_name, path: root}] ++
                  if(category,
                    do: [%{name: category.name, path: "#{root}##{category.slug}"}],
                    else: []
                  ),
              title: title,
              # A shorter <title> for search results, where Google cuts long ones; the heading keeps `title`.
              meta_title: Map.get(meta, "meta_title", title),
              description: Map.fetch!(meta, "description"),
              published: Date.from_iso8601!(Map.fetch!(meta, "published")),
              updated: Date.from_iso8601!(Map.fetch!(meta, "updated")),
              category: category,
              read_next: Map.get(meta, "read_next", []),
              # Feature pages wrap their tables in `feature_layout/1`.
              html:
                if(section == :feature,
                  do: html,
                  else: GuideMarkdown.keep_tables_out_of_snippets(html)
                ),
              faq: GuideMarkdown.faq(body),
              product_top:
                if product_top = meta["product_top"] do
                  %{
                    heading: Map.fetch!(product_top, "heading"),
                    text: Map.fetch!(product_top, "text")
                  }
                end,
              layout: if(section == :feature, do: GuideMarkdown.feature_layout(html)),
              landing: if(section == :feature, do: landing.(Map.get(meta, "landing") || %{})),
              # Body images recompile this module when they change.
              resources:
                for(
                  [_, src] <- Regex.scan(~r/<img src="([^"]+)"/, html),
                  do: Path.join(@static_dir, src)
                )
            }
          end)
          |> Enum.sort_by(& &1.published, {:desc, Date})

  for guide <- @guides, resource <- guide.resources do
    @external_resource resource
  end

  @guides Enum.map(@guides, &Map.delete(&1, :resources))

  guide_slugs = for guide <- @guides, guide.section == :guide, do: guide.slug

  for guide <- @guides, slug <- guide.read_next, slug == guide.slug or slug not in guide_slugs do
    raise "#{guide.path}: read_next must name another guide, got #{inspect(slug)}"
  end

  @doc "Lists the published guides of `/poradnik`, newest first."
  @spec all() :: [guide()]
  def all, do: in_section(:guide)

  @doc "Lists the published pages of a section, newest first."
  @spec in_section(section()) :: [guide()]
  def in_section(section), do: Enum.filter(@guides, &(&1.section == section and published?(&1)))

  @doc "Whether any news is published: until then `/blog` returns 404 and nothing links to it."
  @spec news?() :: boolean()
  def news?, do: in_section(:news) != []

  @doc "Lists the paths of pages that are not published yet, so static lists can leave them out."
  @spec scheduled_paths() :: [String.t()]
  def scheduled_paths do
    scheduled = for guide <- @guides, not published?(guide), do: guide.path
    if news?(), do: scheduled, else: ["/blog" | scheduled]
  end

  @show_scheduled Application.compile_env(:firmowid, :environment) == :dev

  defp published?(guide), do: @show_scheduled or not Date.after?(guide.published, LocalDate.today())

  @doc """
  Returns the heading and introduction of the guide index, the heading of the
  read-next list and the label of the sign-up button under a guide.
  """
  @spec index_page() :: %{
          heading: String.t(),
          intro: String.t(),
          read_next: String.t(),
          product_register: String.t()
        }
  def index_page, do: @index_page

  @doc "Returns the label of links from the /funkcje tiles to the feature pages."
  @spec feature_link_label() :: String.t()
  def feature_link_label, do: @feature_link_label

  @doc "Returns the Polish search description of the /funkcje page."
  @spec features_description() :: String.t()
  def features_description, do: @features_description

  @doc "Returns the heading of the /funkcje list of feature pages that have no tile."
  @spec features_more_heading() :: String.t()
  def features_more_heading, do: @features_more_heading

  @doc """
  Returns the Polish /funkcje index: every feature in groups, each with a link and,
  when it is not on every plan, the `Firmowid.Billing.PlanCatalog` feature that sets its plan.
  """
  @spec features_hub() :: map()
  def features_hub, do: @features_hub

  @doc "Returns the fixed texts of the feature page layout (links, buttons, quote author)."
  @spec feature_page() :: %{atom() => String.t()}
  def feature_page, do: @feature_page

  @doc "Returns the heading, introduction, search title and description of the help index."
  @spec help_index_page() :: %{
          heading: String.t(),
          intro: String.t(),
          title: String.t(),
          description: String.t()
        }
  def help_index_page, do: @help_index_page

  @doc "Returns the heading, introduction, search title and description of the news index."
  @spec news_index_page() :: %{
          heading: String.t(),
          intro: String.t(),
          title: String.t(),
          description: String.t()
        }
  def news_index_page, do: @news_index_page

  @doc """
  Lists the categories of a section (`:guide` or `:help`) in display order with
  their pages, newest first, skipping empty ones.
  """
  @spec by_category(section()) :: [{category(), [guide()]}]
  def by_category(section \\ :guide) do
    categories = if section == :help, do: @help_categories, else: @categories
    pages = in_section(section)

    for category <- categories,
        guides = Enum.filter(pages, &(&1.category.slug == category.slug)),
        guides != [],
        do: {category, guides}
  end

  @doc """
  Lists `count` other guides to read after `guide`: the published ones from its
  `read_next`, in that order. If they are too few, the newest guides of its
  category follow, then the newest from the other categories.
  """
  @spec read_next(guide(), pos_integer()) :: [guide()]
  def read_next(guide, count \\ 3) do
    guides = Enum.reject(all(), &(&1.slug == guide.slug))
    chosen = for slug <- guide.read_next, next = Enum.find(guides, &(&1.slug == slug)), do: next
    {same, other} = Enum.split_with(guides, &(&1.category.slug == guide.category.slug))

    (chosen ++ same ++ other) |> Enum.uniq_by(& &1.slug) |> Enum.take(count)
  end

  @doc "Finds a published page of a section by its slug."
  @spec fetch(String.t(), section()) :: {:ok, guide()} | :error
  def fetch(slug, section \\ :guide) do
    case Enum.find(in_section(section), &(&1.slug == slug)) do
      nil -> :error
      guide -> {:ok, guide}
    end
  end
end
