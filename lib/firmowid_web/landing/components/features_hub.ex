defmodule FirmowidWeb.Landing.Components.FeaturesHub do
  @moduledoc """
  The Polish /funkcje page: a tile for every group of features that scrolls to it, then
  every feature in its group with an icon, its plan and a link, most used first; then
  what Firmowid does not do, and questions with FAQPage structured data.
  """

  use FirmowidWeb, :html

  alias Firmowid.Billing.PlanCatalog
  alias FirmowidWeb.Landing.Utilities.Guides
  alias Phoenix.LiveView.Rendered

  @doc """
  Renders the feature index from `priv/guides/funkcje/index.yml`. An item's plan label
  comes from `PlanCatalog.plan_with/1`, so it follows the pricing.
  """
  @spec features_hub(map()) :: Rendered.t()

  # sobelow_skip ["XSS.Raw"]
  # JSON encoding and escaping '<' prevent the answers from closing the script element.
  def features_hub(assigns) do
    hub = Guides.features_hub()

    groups =
      Enum.map(hub.groups, fn group ->
        %{group | items: Enum.map(group.items, &Map.put(&1, :plan, plan_label(&1, hub)))}
      end)

    assigns = assign(assigns, hub: hub, groups: groups, schema: encode_schema(hub.faqs))

    ~H"""
    <section id="funkcje" class="py-18 lg:py-26">
      <div class="mx-auto w-[calc(100%-var(--spacing)*8)] max-w-284.75 lg:w-[calc(100%-var(--spacing)*16)]">
        <header class="max-w-180">
          <p class="mb-4 text-xs font-bold tracking-[0.08em] text-(--landing-accent) uppercase">
            {@hub.kicker}
          </p>
          <h1 class="text-[38px] leading-[1.1] font-bold tracking-[-0.03em] text-balance lg:text-[48px] lg:leading-[50px] lg:tracking-[-1px]">
            {@hub.heading}
          </h1>
          <p class="mt-6 text-h5/6.75 text-grey-700">{@hub.intro}</p>
          <ul class="mt-6 grid gap-2 text-base/6.75 text-grey-900">
            <li :for={line <- @hub.summary} class="flex items-baseline gap-3">
              <span
                class="h-3.25 w-3 shrink-0 bg-teal-700 mask-[url('/images/landing/icons/check.svg')] mask-contain mask-center mask-no-repeat"
                aria-hidden="true"
              ></span>{line}
            </li>
          </ul>
        </header>

        <nav aria-label={@hub.nav_label} class="mt-10">
          <ul class="grid gap-4 md:grid-cols-2 lg:grid-cols-3">
            <li :for={group <- @groups}>
              <a
                href={"##{group.id}"}
                class="flex h-full flex-col rounded-2xl border border-rust-500 bg-white p-7 hover:border-(--landing-accent)"
              >
                <span
                  class="mb-5 flex size-14 items-center justify-center rounded-2xl bg-rust-700 text-white"
                  aria-hidden="true"
                >
                  <span class={icon_styles(group.icon, "size-7")}></span>
                </span>
                <span class="text-xl/[1.2] font-bold text-grey-900">{group.name}</span>
                <span class="mt-2 grow text-base/6.75 text-grey-700">{group.text}</span>
                <span class="mt-4 text-xs font-bold tracking-[0.06em] text-rust-700 uppercase">
                  {count_label(length(group.items), @hub.count_labels)} ↓
                </span>
              </a>
            </li>
          </ul>
        </nav>

        <section
          :for={group <- @groups}
          id={group.id}
          aria-labelledby={"#{group.id}-naglowek"}
          class="mt-16 border-t border-(--landing-line) pt-10 lg:mt-20"
        >
          <p class="mb-3 text-xs font-bold tracking-[0.08em] text-(--landing-accent) uppercase">
            {group.name}
          </p>
          <h2
            id={"#{group.id}-naglowek"}
            class="text-[30px] leading-[1.15] font-bold tracking-[-0.03em] text-grey-900 lg:text-[2.25rem]"
          >
            {group.heading}
          </h2>
          <ul class="mt-8 grid gap-4 md:grid-cols-2 lg:grid-cols-3">
            <li :for={item <- group.items}>
              <a
                href={item.href}
                class="flex h-full flex-col rounded-2xl border border-[#e3b79b] bg-white p-6 hover:border-(--landing-accent)"
              >
                <span
                  class="mb-4 flex size-11 items-center justify-center rounded-xl bg-rust-100 text-rust-700"
                  aria-hidden="true"
                >
                  <span class={icon_styles(item.icon, "size-6")}></span>
                </span>
                <h3 class="text-lg leading-[1.2] font-bold text-grey-900">{item.name}</h3>
                <p class="mt-2 grow text-base/6.75 text-grey-700">{item.text}</p>
                <p class="mt-4 text-xs font-bold tracking-[0.06em] text-teal-700 uppercase">
                  {item.plan}
                </p>
              </a>
            </li>
          </ul>
        </section>

        <section
          aria-labelledby="czego-nie-robi"
          class="mt-16 border-t border-(--landing-line) pt-10 lg:mt-20"
        >
          <h2
            id="czego-nie-robi"
            class="text-[30px] leading-[1.15] font-bold tracking-[-0.03em] text-grey-900 lg:text-[2.25rem]"
          >
            {@hub.limits_heading}
          </h2>
          <ul class="mt-6 grid max-w-180 list-disc gap-2 pl-5 text-base/6.75 text-grey-700">
            <li :for={line <- @hub.limits}>{line}</li>
          </ul>
        </section>

        <section
          id="pytania"
          aria-labelledby="pytania-naglowek"
          class="mt-16 border-t border-(--landing-line) pt-10 lg:mt-20"
        >
          <h2
            id="pytania-naglowek"
            class="text-[30px] leading-[1.15] font-bold tracking-[-0.03em] text-grey-900 lg:text-[2.25rem]"
          >
            {@hub.faq_heading}
          </h2>
          <dl class="mt-6 grid max-w-180 gap-6">
            <div :for={faq <- @hub.faqs}>
              <dt class="text-h5 font-semibold text-grey-900">{faq.question}</dt>
              <dd class="mt-2 text-base/6.75 text-grey-700">{faq.answer}</dd>
            </div>
          </dl>
        </section>
      </div>

      <script type="application/ld+json">
        <%= Phoenix.HTML.raw(@schema) %>
      </script>
    </section>
    """
  end

  # A Heroicons class from index.yml with its size.
  defp icon_styles(icon, size), do: [size, icon]

  # "6 funkcji", "4 funkcje", "1 funkcja": Polish plural forms.
  defp count_label(1, labels), do: "1 #{labels.one}"

  defp count_label(count, labels) when rem(count, 10) in 2..4 and rem(count, 100) not in 12..14,
    do: "#{count} #{labels.few}"

  defp count_label(count, labels), do: "#{count} #{labels.many}"

  defp plan_label(%{feature: nil}, hub), do: hub.plan_labels.free

  defp plan_label(%{feature: feature}, hub), do: Map.fetch!(hub.plan_labels, PlanCatalog.plan_with(feature))

  defp encode_schema(faqs) do
    %{
      "@context" => "https://schema.org",
      "@type" => "FAQPage",
      "mainEntity" =>
        Enum.map(faqs, fn faq ->
          %{
            "@type" => "Question",
            "name" => faq.question,
            "acceptedAnswer" => %{"@type" => "Answer", "text" => faq.answer}
          }
        end)
    }
    |> Jason.encode!()
    |> String.replace("<", "\\u003c")
  end
end
