defmodule FirmowidWeb.Timetracker.Components.Session do
  @moduledoc false
  use FirmowidWeb, :html

  import FirmowidUI.Components.Button
  import FirmowidUI.Components.Link
  import FirmowidWeb.DesignSystem.Components.CoreComponents
  import FirmowidWeb.DesignSystem.Components.Tooltip
  import Phoenix.Component, except: [link: 1]

  alias Firmowid.TimeFormatter
  alias FirmowidWeb.Timetracker.Utilities.GroupedSessionForm
  alias FirmowidWeb.Timetracker.Utilities.Navigation
  alias FirmowidWeb.Timetracker.Views.Index
  alias Phoenix.HTML.FormField
  alias Phoenix.LiveView.Rendered

  attr :sessions, :list, required: true
  attr :active_projects, :list, required: true
  attr :projects_by_id, :map, required: true

  attr :filter, :map,
    default: nil,
    doc: "the project and month the list is narrowed to; its rows leave out the project"

  attr :highlighted, :boolean,
    default: false,
    doc: "lights the row up for a moment and scrolls to it, for a task a link points at"

  attr :highlighted_session, :boolean,
    default: false,
    doc: "lights the row up grey for a moment, for a session the list just jumped to"

  attr :draft, :map,
    default: nil,
    doc: "the form's unsaved params, rendered instead of the stored sessions (see `Index`)"

  attr :split, :map,
    default: nil,
    doc: "the session being split off into a new task (see `Index`), when it is one of this row's"

  attr :day_tasks, :list,
    default: [],
    doc: "the rows of the same day, offered as tasks the split-off session can move to"

  attr :can_resume, :boolean,
    default: false,
    doc: "offers to start the row's task again from now, when its project is still active"

  def render(assigns) do
    ~H"""
    <% parent_session = hd(@sessions) %>
    <% form_id = "edit-session-form-#{parent_session.id}" %>
    <% popover_id = "edit-sessions-popover-#{parent_session.id}" %>
    <% split_here = @split != nil && Enum.any?(@sessions, &(&1.id == @split.id)) %>
    <% resume =
      if @can_resume and not split_here and
           Enum.any?(@active_projects, &(&1.id == parent_session.project_id)),
         do: resume(parent_session) %>
    <.form
      :let={sessions_form}
      as={:sessions_form}
      id={form_id}
      for={
        if @draft,
          do: GroupedSessionForm.changeset(@draft),
          else: GroupedSessionForm.from_sessions(@sessions)
      }
      phx-submit={
        if split_here,
          do: JS.push("validate_and_update_list_onsubmit"),
          else: JS.push("validate_and_update_list_onsubmit") |> close_edit(popover_id)
      }
      phx-change="validate_and_update_list_onchange"
      phx-auto-recover="ignore"
      class={
        [
          # Figma "Sesja · wiersz / mobile": the title over two lines, the project, session count
          # and work mode below it, the time on the right across both. The popovers' empty
          # focus wraps share the first cell instead of opening a row.
          "group/row relative flex w-full min-w-0 flex-row items-center border-b px-2 max-md:grid max-md:grid-cols-[auto_auto_minmax(0,1fr)_auto] max-md:gap-y-1 max-md:*:[[phx-hook$=FocusWrap]]:col-start-1 max-md:*:[[phx-hook$=FocusWrap]]:row-start-1",
          if(@filter, do: "min-h-12 border-grey-200 py-2", else: "border-grey-100 py-3"),
          @highlighted &&
            "animate-[t-row-highlight_2.4s_ease-out] rounded-sm outline -outline-offset-1 outline-transparent motion-reduce:animate-none",
          @highlighted_session && "animate-[t-row-jump-highlight_2.4s_ease-out]"
        ]
      }
      phx-hook={@highlighted && "ScrollIntoView"}
    >
      <input :for={s <- @sessions} type="hidden" name="sessions_form[ids][]" value={s.id} />
      <input
        type="hidden"
        id={sessions_form[:project_id].id}
        name={sessions_form[:project_id].name}
        value={sessions_form[:project_id].value}
      />

      <%!-- Pulled left so the title's hover background starts at the row's edge, as in Figma. --%>
      <div class="group -ml-2 flex min-w-0 flex-1 flex-row items-center gap-[11px] max-md:contents">
        <%!-- On phones the title shows as text that wraps; the field lies over it and shows up
        only while it is being edited, as an input keeps to one line. --%>
        <div class="group/title contents max-md:relative max-md:col-span-3 max-md:col-start-1 max-md:row-start-1 max-md:block max-md:min-w-0">
          <span
            aria-hidden="true"
            class="hidden role-body wrap-break-word text-grey-900 group-focus-within/title:invisible max-md:line-clamp-2"
          >
            {sessions_form[:title].value}
          </span>
          <.hidden_input>
            <:input>
              <%!-- In the filtered list a title stands for a whole task, so say that renaming moves all its sessions. --%>
              <.tooltip
                :if={@filter && length(@sessions) > 1}
                id={"task-rename-#{parent_session.id}"}
                text={
                  ngettext(
                    "The change applies to the %{count} session of this task in %{month}",
                    "The change applies to all %{count} sessions of this task in %{month}",
                    length(@sessions),
                    month: Index.month_after_in(@filter.month)
                  )
                }
                variant="hint"
                placement="top-start"
                class="max-w-full min-w-0 max-md:static"
              >
                <.title_input field={sessions_form[:title]} />
              </.tooltip>
              <.title_input :if={!(@filter && length(@sessions) > 1)} field={sessions_form[:title]} />
            </:input>
          </.hidden_input>
        </div>

        <span
          :if={length(@sessions) > 1}
          class="shrink-0 text-sm role-secondary whitespace-nowrap max-md:col-start-2 max-md:row-start-2 max-md:ml-2"
        >
          | {ngettext("%{count} session", "%{count} sessions", length(@sessions))}
        </span>

        <%!-- TODO(design-review): play icon after the title, shown on hover and focus; alternative:
        beside the row's time. The negative margin keeps the row's height. --%>
        <.icon_button
          :if={resume}
          id={"resume-#{parent_session.id}"}
          label={pgettext("session", "Resume")}
          phx-click={resume}
          class="-my-1 opacity-0 group-hover/row:opacity-100 focus-visible:opacity-100 max-lg:hidden any-pointer-coarse:opacity-100"
        >
          <Lucideicons.play aria-hidden="true" />
        </.icon_button>

        <.button
          type="button"
          phx-click={JS.focus(to: "##{sessions_form[:title].id}")}
          variant="unstyled"
          class="opacity-0 transition group-hover:opacity-100 focus:outline-hidden max-md:hidden"
        >
          <span class="sr-only">{gettext("Edit title")}</span>
        </.button>
      </div>

      <% select_id = "session-project-select-#{parent_session.id}" %>
      <%!-- The row's items are spaced by margins, as the popovers' focus wraps would take a gap. --%>
      <%!-- The column keeps Figma's width, the hover background only the name's. --%>
      <span
        :if={!@filter}
        class="-mr-2 ml-[3px] flex min-w-0 justify-end max-md:col-start-1 max-md:row-start-2 max-md:-ml-2 max-md:justify-start md:w-39 md:shrink-0"
      >
        <.button
          id={"project-select-#{parent_session.id}"}
          type="button"
          phx-click={show_popover(select_id)}
          disabled={parent_session.lockdown}
          variant="unstyled"
          class={[
            "block max-w-full min-w-0 cursor-pointer truncate border-none text-xs/7 font-medium text-grey-600 uppercase focus:ring-0 disabled:pointer-events-none",
            row_control_styles()
          ]}
        >
          {case Enum.find(@active_projects, &(&1.id == parent_session.project_id)) do
            nil -> gettext("Select")
            project -> project.name
          end}
        </.button>
      </span>

      <.popover
        :if={!@filter}
        placement="bottom-end"
        id={select_id}
        reference_id={"project-select-#{parent_session.id}"}
        data-offset="4"
        class={["origin-top-right", dropdown_panel_styles()]}
      >
        <ul
          id={"session-project-options-#{parent_session.id}"}
          role="listbox"
          aria-label={gettext("Project")}
          phx-hook="ListboxKeys"
          class="flex flex-col overflow-auto"
        >
          <li :for={project <- @active_projects} role="none">
            <.dropdown_option
              selected={project.id == parent_session.project_id}
              title={project.name}
              phx-click={
                JS.set_attribute(
                  {"value", project.id},
                  to: "##{sessions_form[:project_id].id}"
                )
                |> JS.dispatch("submit", to: "##{form_id}")
                |> hide_popover(select_id)
              }
            >
              {project.name}
            </.dropdown_option>
          </li>
        </ul>
      </.popover>

      <.work_mode :if={!@filter} sessions={@sessions} />

      <% total_duration = @sessions |> Index.calculate_total_duration() %>
      <span class={[
        "-mr-2 flex w-18 shrink-0 justify-end max-md:col-start-4 max-md:row-span-2 max-md:row-start-1 max-md:ml-3 max-md:w-auto",
        if(@filter, do: "ml-1", else: "ml-[3px]")
      ]}>
        <.button
          class={
            [
              # Figma "Czas (aktywny)": the time sits on grey-200 while its form is open.
              "block py-1 text-sm font-semibold text-grey-900 tabular-nums group-has-[[data-edit-popover][data-popover-open]]/row:bg-grey-200",
              row_control_styles()
            ]
          }
          id={"session-timer-#{parent_session.id}"}
          type="button"
          phx-click={
            if split_here,
              do: open_edit(popover_id, parent_session.id) |> JS.push("cancel_split"),
              else: open_edit(popover_id, parent_session.id)
          }
          phx-hook="Timer"
          data-start_time={DateTime.shift(DateTime.utc_now(), second: -1 * total_duration)}
          data-format="short"
          data-disabled={parent_session.end_datetime != nil}
          variant="unstyled"
        >
          <% label = TimeFormatter.format_timer(total_duration) %>
          <%!-- Running sessions get their text from the Timer hook. A finished one
          pops in the digits a save changed. --%>
          <%= if parent_session.end_datetime do %>
            <span
              id={"session-duration-#{parent_session.id}"}
              class="group/digits inline-flex"
              data-value={label}
              data-changed-only
              phx-hook="NumberPopIn"
            >
              <span
                :for={digit <- String.graphemes(label)}
                class="inline-block will-change-[transform,opacity,filter] group-data-animating/digits:data-changed:animate-[t-digit-pop-in_var(--digit-dur)_var(--digit-ease)_both] motion-reduce:animate-none!"
              >
                {digit}
              </span>
            </span>
          <% else %>
            {label}
          <% end %>
        </.button>
      </span>

      <%!-- Sits in the list's right padding, so the row keeps its width. Desktop only. --%>
      <% session_month = Index.session_month(parent_session) %>
      <% filter_label =
        gettext("Show %{project} sessions in %{month}",
          project: @projects_by_id[parent_session.project_id].name,
          month: Index.month_after_in(session_month)
        ) %>
      <.tooltip
        :if={!@filter}
        id={"session-filter-#{parent_session.id}"}
        text={filter_label}
        variant="hint"
        placement="top-end"
        class="absolute top-1/2 -right-7 -translate-y-1/2 opacity-0 transition group-hover/row:opacity-100 focus-within:opacity-100 max-md:hidden"
      >
        <.link
          patch={Navigation.project_sessions_path(parent_session.project_id, session_month)}
          kind="unstyled"
          class="group/filter rounded p-1 text-grey-600 transition-colors hover:text-grey-900 focus-visible:text-grey-900"
          aria-label={filter_label}
        >
          <%!-- On hover the funnel darkens and fills in, with no background behind it. --%>
          <.figma_icon
            name="filter"
            class="size-4 transition-colors group-hover/filter:fill-current group-focus-visible/filter:fill-current"
          />
        </.link>
      </.tooltip>

      <% single? = length(@sessions) == 1 %>
      <%!-- Below 1024px: the dim behind the sheet, over the sidebar and top bar; a tap on it closes the sheet. --%>
      <div
        class="pointer-events-auto fixed inset-0 z-60 hidden bg-black/40 max-lg:group-has-[[data-edit-popover][data-popover-open]]/row:block"
        phx-click={
          if split_here,
            do: close_edit(popover_id) |> JS.push("cancel_split"),
            else: close_edit(popover_id)
        }
        aria-hidden="true"
      >
      </div>
      <.popover
        id={popover_id}
        reference_id={form_id}
        placement="bottom-end"
        data-hide={close_edit(popover_id)}
        data-edit-popover
        tabindex="-1"
        class={
          [
            # Below 1024px: the form is a bottom sheet (Figma "Bottom sheet · Edycja sesji"). The
            # inline position the Popover hook sets is overridden; the overlay before this
            # popover dims the page.
            "origin-top-right rounded border border-grey-200 bg-white py-4 shadow-small outline-none max-lg:fixed! max-lg:inset-x-0! max-lg:top-auto! max-lg:bottom-0! max-lg:z-70! max-lg:w-full! max-lg:origin-bottom max-lg:rounded-b-none max-lg:border-0 max-lg:p-0 max-lg:pt-2 max-lg:shadow-none lg:px-[23px]",
            dropdown_styles()
          ]
        }
      >
        <div class="space-y-8 max-lg:flex max-lg:max-h-[calc(100dvh-4rem)] max-lg:flex-col max-lg:space-y-0">
          <div class="mx-auto mb-4 h-1 w-10 shrink-0 rounded bg-grey-200 lg:hidden" aria-hidden="true">
          </div>
          <div class="mb-4 flex shrink-0 items-center gap-4 px-4 lg:hidden">
            <div class="min-w-0 flex-1">
              <p class="truncate role-card-title">{parent_session.title}</p>
              <p class="truncate text-xs role-secondary">
                {sheet_subtitle(
                  @projects_by_id[parent_session.project_id],
                  parent_session,
                  length(@sessions)
                )}
              </p>
            </div>
            <.icon_button
              label={gettext("Close")}
              native_title={false}
              phx-click={
                if split_here,
                  do: close_edit(popover_id) |> JS.push("cancel_split"),
                  else: close_edit(popover_id)
              }
              class="size-12 shrink-0 text-grey-900 [&>svg]:size-5"
            >
              <.figma_icon name="close" />
            </.icon_button>
          </div>
          <%!-- One session sets its work mode below; several get a column each. On phones the
        popover is as wide as the screen: the date and the two times share a row, under the
        session's name, and the workplace takes a row of its own. --%>
          <div class={[
            "grid gap-x-4 max-lg:min-h-0 max-lg:grid-cols-2 max-lg:overflow-y-auto max-lg:overscroll-contain max-lg:px-4",
            if(single?,
              do: "lg:grid-cols-[minmax(58px,auto)_136px_109px_109px_24px]",
              else: "lg:grid-cols-[minmax(58px,auto)_136px_109px_109px_120px_24px]"
            )
          ]}>
            <div class="col-span-full grid grid-cols-subgrid text-sm text-grey-600 max-lg:hidden">
              <p class="col-start-2 pr-2 pl-1">{gettext("Date")}</p>
              <p class="pr-2 pl-1">{pgettext("time range column", "From")}</p>
              <p class="pr-2 pl-1">{pgettext("time range column", "To")}</p>
              <p :if={!single?} class="pr-2 pl-1">
                {pgettext("session column", "Place")}
              </p>
            </div>
            <div class={[
              "col-span-full mt-2 grid grid-cols-subgrid items-center gap-y-4 max-lg:mt-0",
              !single? && "lg:gap-y-[22px]"
            ]}>
              <.inputs_for :let={session} field={sessions_form[:start_end_times]}>
                <.input type="hidden" field={session[:id]} />
                <%= if overnight_session?(session) do %>
                  <div class="col-span-full grid grid-cols-subgrid items-center gap-y-2 **:data-field-error:pbe-1">
                    <p class={session_label_styles()}>
                      {gettext("Session %{number}", number: session.index + 1)}
                    </p>
                    <.date_field field={session[:date]} />
                    <.time_field
                      field={session[:start_time]}
                      value={format_time(session[:start_time].value)}
                    />
                    <.time_field name="time_placeholder" value="" readonly disabled />
                    <.workplace_select :if={!single?} field={session[:is_remote]} />
                    <div />

                    <div />
                    <.date_field field={session[:end_date]} />
                    <.time_field name="time_placeholder" value="" readonly disabled />
                    <.time_field
                      field={session[:end_time]}
                      value={format_time(session[:end_time].value)}
                    />
                    <div :if={!single?} />
                    <.button
                      type="button"
                      phx-click="collapse_overnight_session"
                      phx-value-id={session[:id].value}
                      data-confirm={
                        gettext(
                          "Shorten the overnight session to one day? The time after midnight will be removed and cannot be restored."
                        )
                      }
                      variant="unstyled"
                      aria-label={gettext("Shorten session to one day")}
                    >
                      <.figma_icon name="trash" class={trash_icon_styles()} />
                    </.button>
                  </div>
                <% else %>
                  <% split? = split_here && @split.id == session[:id].value %>
                  <%!-- Figma "Wydzielanie sesji": the session being split off and the fields of its
                new task share a grey block, under the session wherever it stands. Every row
                keeps the block, so opening and closing it are transitions both ways. --%>
                  <div
                    id={"split-block-#{session[:id].value}"}
                    class={[
                      "group/block col-span-full -mx-2 grid grid-cols-subgrid items-center rounded px-2 **:data-field-error:pbe-1",
                      split_transition_styles(),
                      session.index > 0 && "max-lg:border-t max-lg:border-grey-200 max-lg:pt-4",
                      if(split?,
                        do:
                          "gap-y-2 bg-grey-100 py-2 data-closing:gap-y-0 data-closing:bg-transparent data-closing:py-0",
                        else: "gap-y-0 py-0 max-lg:mx-0 max-lg:px-0"
                      )
                    ]}
                  >
                    <p class={[
                      "max-lg:relative max-lg:top-1 max-lg:col-start-1 max-lg:row-start-1 max-lg:text-sm max-lg:font-normal max-lg:text-grey-900",
                      session_label_styles(),
                      single? && "max-lg:hidden"
                    ]}>
                      {gettext("Session %{number}", number: session.index + 1)}
                    </p>
                    <.mobile_field
                      label={gettext("Date")}
                      class={["max-lg:col-span-2", !single? && "max-lg:mt-4"]}
                    >
                      <.date_field field={session[:date]} />
                    </.mobile_field>
                    <.mobile_field label={pgettext("time range column", "From")} class="max-lg:mt-4">
                      <.time_field
                        field={session[:start_time]}
                        value={format_time(session[:start_time].value)}
                      />
                    </.mobile_field>
                    <.mobile_field label={pgettext("time range column", "To")} class="max-lg:mt-4">
                      <.time_field
                        field={session[:end_time]}
                        value={format_time(session[:end_time].value)}
                      />
                    </.mobile_field>
                    <.workplace_select :if={!single?} field={session[:is_remote]} />
                    <.tooltip
                      :if={split?}
                      id={"split-cancel-#{session[:id].value}"}
                      text={gettext("Do not split off")}
                      variant="hint"
                      placement="top"
                      class="max-lg:col-start-2 max-lg:row-start-1 max-lg:justify-self-end"
                    >
                      <.icon_button
                        label={gettext("Do not split off")}
                        native_title={false}
                        phx-click={close_split(session[:id].value)}
                        class="w-8 text-grey-900 max-lg:size-12"
                      >
                        <Lucideicons.x />
                      </.icon_button>
                    </.tooltip>
                    <%!-- A task of one session has nothing to split off: it keeps the bin. --%>
                    <.button
                      :if={single?}
                      id={"delete-session-#{session[:id].value}"}
                      type="button"
                      phx-click="delete_session"
                      phx-value-id={session[:id].value}
                      variant="unstyled"
                      aria-label={gettext("Delete session")}
                      class="flex justify-center max-lg:hidden"
                    >
                      <.figma_icon name="trash" class={trash_icon_styles()} />
                    </.button>
                    <.menu
                      :if={!split? && !single?}
                      id={"session-menu-#{session[:id].value}"}
                      label={gettext("Session actions")}
                      class="max-lg:col-start-2 max-lg:row-start-1 max-lg:-mb-2 max-lg:justify-self-end"
                      trigger_class="max-lg:size-12 max-lg:aria-expanded:bg-grey-700 max-lg:aria-expanded:text-white max-lg:[&>svg]:size-5"
                    >
                      <:trigger>
                        <Lucideicons.ellipsis_vertical class="max-lg:hidden" />
                        <%!-- The icon set's "horizontal" name draws the vertical dots. --%>
                        <.figma_icon name="three_dots_horizontal" class="lg:hidden" />
                      </:trigger>
                      <%!-- A running session is renamed in the form on the left. --%>
                      <.menu_item
                        :if={session[:end_time].value}
                        phx-click={
                          JS.remove_attribute("data-closing",
                            to: "#split-block-#{session[:id].value}"
                          )
                          |> JS.push("start_split", value: %{id: session[:id].value})
                        }
                      >
                        {gettext("Split off into a separate task")}
                      </.menu_item>
                      <.menu_item
                        tone="danger"
                        phx-click="delete_session"
                        phx-value-id={session[:id].value}
                      >
                        {gettext("Delete session")}
                      </.menu_item>
                    </.menu>
                    <%!-- The new task's fields unfold from no height (rows 0fr → 1fr) and fade
                  in; closing, they fade out and stay until the row has folded. --%>
                    <div
                      :if={!single?}
                      id={"split-row-#{session[:id].value}"}
                      class={[
                        "col-span-full grid grid-cols-subgrid",
                        split_transition_styles(),
                        if(split?,
                          do: "grid-rows-[1fr] group-data-closing/block:grid-rows-[0fr]",
                          else: "grid-rows-[0fr]"
                        )
                      ]}
                    >
                      <div class={[
                        "col-span-full grid min-h-0 grid-cols-subgrid group-data-closing/block:overflow-hidden",
                        !split? && "overflow-hidden"
                      ]}>
                        <div
                          :if={split?}
                          id={"split-fields-#{session[:id].value}"}
                          class="col-span-full grid grid-cols-subgrid gap-y-2 transition-opacity delay-75 duration-200 ease-out group-data-closing/block:opacity-0 group-data-closing/block:delay-0 group-data-closing/block:duration-150 starting:opacity-0"
                        >
                          <.split_fields
                            split={@split}
                            form_field={sessions_form[:split]}
                            active_projects={@active_projects}
                            projects_by_id={@projects_by_id}
                            suggestions={split_suggestions(@split, @day_tasks)}
                          />
                        </div>
                      </div>
                    </div>
                  </div>
                <% end %>
              </.inputs_for>
            </div>
          </div>

          <div class={[
            "flex items-center justify-end gap-3 max-lg:shrink-0 max-lg:flex-wrap max-lg:gap-y-6 max-lg:px-4 max-lg:pb-8",
            if(single?, do: "max-lg:mt-4", else: "max-lg:mt-6"),
            length(@sessions) > 2 && "max-lg:mt-3! max-lg:border-t max-lg:border-grey-200 max-lg:pt-3"
          ]}>
            <%!-- Beside the buttons, so the choice stays within reach; on phones it is the toggle above them. --%>
            <.workplace_switch
              :if={single?}
              name={sessions_form[:start_end_times].name <> "[0][is_remote]"}
              remote={parent_session.is_remote}
            />
            <div class="flex shrink-0 items-center gap-3 max-lg:w-full max-lg:gap-4">
              <%!-- Phones: the bin sits left of Save, and the sheet's X is the way out. --%>
              <.button
                :if={single?}
                type="button"
                phx-click={JS.dispatch("click", to: "#delete-session-#{parent_session.id}")}
                variant="unstyled"
                aria-label={gettext("Delete session")}
                class="flex size-12 shrink-0 items-center justify-center rounded border border-grey-200 text-grey-900 lg:hidden"
              >
                <.figma_icon name="trash" class="size-5" />
              </.button>
              <.button
                type="button"
                variant="outline"
                size="small"
                class="w-[82px] rounded! text-grey-900 max-lg:hidden"
                phx-click={
                  if split_here,
                    do: close_edit(popover_id) |> JS.push("cancel_split"),
                    else: close_edit(popover_id)
                }
              >
                {gettext("Cancel")}
              </.button>
              <%!-- TODO(design-review): text button between the bin and Save; alternative: in the
              sheet's header. --%>
              <.button
                :if={resume}
                id={"resume-sheet-#{parent_session.id}"}
                type="button"
                variant="outline"
                size="small"
                phx-click={close_edit(resume, popover_id)}
                class="h-12! flex-1 rounded! text-base! text-grey-900 lg:hidden"
              >
                {pgettext("session", "Resume")}
              </.button>
              <.button
                type="submit"
                variant="special"
                size="small"
                class="rounded! max-lg:h-12! max-lg:flex-1 max-lg:text-base!"
              >
                {gettext("Save")}
              </.button>
            </div>
          </div>
        </div>
      </.popover>
    </.form>
    """
  end

  attr :sessions, :list, required: true

  # Where the row's sessions were worked: a house when remote, a lighter house
  # with a tooltip when only some were, nothing for the office. A click opens a
  # list that switches all the row's sessions at once.
  defp work_mode(assigns) do
    parent_session = hd(assigns.sessions)
    remote_count = Enum.count(assigns.sessions, & &1.is_remote)

    mode =
      cond do
        remote_count == 0 -> :office
        remote_count == length(assigns.sessions) -> :remote
        true -> :mixed
      end

    assigns =
      assign(assigns,
        id: parent_session.id,
        locked?: parent_session.lockdown,
        mode: mode,
        remote_count: remote_count
      )

    ~H"""
    <div class="group/mode-slot ml-[11px] flex h-6 w-10 shrink-0 items-center max-md:col-start-3 max-md:row-start-2 max-md:ml-1 max-md:w-auto">
      <.tooltip
        :if={@mode == :mixed}
        id={"session-work-mode-hint-#{@id}"}
        text={
          gettext("%{remote} of %{count} sessions remotely",
            remote: @remote_count,
            count: length(@sessions)
          )
        }
        variant="hint"
        placement="top"
      >
        <.work_mode_control id={@id} mode={@mode} locked?={@locked?} sessions={@sessions} />
      </.tooltip>
      <.work_mode_control
        :if={@mode != :mixed}
        id={@id}
        mode={@mode}
        locked?={@locked?}
        sessions={@sessions}
      />
    </div>
    """
  end

  attr :id, :string, required: true
  attr :mode, :atom, required: true
  attr :locked?, :boolean, required: true
  attr :sessions, :list, required: true

  defp work_mode_control(%{locked?: true} = assigns) do
    ~H"""
    <span class="flex h-6 items-center pl-1">
      <.work_mode_icon mode={@mode} class={work_mode_icon_styles(@mode)} />
    </span>
    """
  end

  defp work_mode_control(assigns) do
    ~H"""
    <% list_id = "session-work-mode-list-#{@id}" %>
    <.button
      id={"session-work-mode-#{@id}"}
      type="button"
      variant="unstyled"
      phx-click={show_popover(list_id)}
      aria-label={
        gettext("Work mode: %{mode}",
          mode:
            case @mode do
              :office -> pgettext("workplace", "In the office")
              :remote -> pgettext("workplace", "Remotely")
              :mixed -> pgettext("workplace", "Partly remote")
            end
        )
      }
      class={[
        "group/mode -ml-1 flex cursor-pointer items-center group-has-[[role=dialog][data-popover-open]]/mode-slot:bg-grey-100",
        row_control_styles()
      ]}
    >
      <.work_mode_icon
        mode={@mode}
        class={[
          "transition group-hover/mode:opacity-100 group-focus-visible/mode:opacity-100 group-has-[[role=dialog][data-popover-open]]/mode-slot:opacity-100",
          work_mode_icon_styles(@mode)
        ]}
      />
    </.button>

    <.popover
      id={list_id}
      reference_id={"session-work-mode-#{@id}"}
      placement="bottom-end"
      data-offset="4"
      class={["origin-top-right", dropdown_panel_styles()]}
    >
      <ul
        id={"session-work-mode-options-#{@id}"}
        role="listbox"
        aria-label={gettext("Workplace")}
        phx-hook="ListboxKeys"
        class="flex flex-col"
      >
        <li :for={{remote?, label} <- work_mode_options()} role="none">
          <.dropdown_option
            selected={@mode == if(remote?, do: :remote, else: :office)}
            phx-click={
              JS.push("set_work_mode",
                value: %{ids: Enum.map(@sessions, & &1.id), is_remote: remote?}
              )
              |> hide_popover(list_id)
            }
          >
            {label}
          </.dropdown_option>
        </li>
      </ul>
    </.popover>
    """
  end

  defp work_mode_options do
    [{false, pgettext("workplace", "In the office")}, {true, pgettext("workplace", "Remotely")}]
  end

  attr :mode, :atom, required: true
  attr :class, :any, default: nil

  defp work_mode_icon(%{mode: :office} = assigns) do
    ~H"""
    <.figma_icon name="company" class={["size-4", @class]} />
    """
  end

  defp work_mode_icon(assigns) do
    ~H"""
    <Lucideicons.house class={["size-4 shrink-0", @class]} aria-hidden="true" />
    """
  end

  # At rest the office shows nothing, a remote row a grey house and a mixed one
  # a lighter house. Hovering the control shows its icon on a grey background.
  defp work_mode_icon_styles(:office), do: "text-grey-500 opacity-0"
  defp work_mode_icon_styles(:remote), do: "text-grey-500"
  defp work_mode_icon_styles(:mixed), do: "text-grey-300"

  # Sends what the page's own form sends for a session started now.
  defp resume(session) do
    JS.push("save",
      value: %{session_form: Map.take(session, [:title, :project_id, :is_remote])}
    )
  end

  # Closes the session form by fading it out and shrinking it a little, after a save as on
  # "Cancel" (DESIGN.md, Motion: popovers leave in 150ms). LiveView holds the list's update
  # until the form is gone, so rows do not move under it. Its transition classes differ from
  # the form's own for the reason in `hide_popover/2`.
  defp close_edit(js \\ %JS{}, popover_id) do
    js
    |> JS.hide(
      to: "##{popover_id}",
      time: 150,
      transition:
        {"[transition:opacity_150ms_ease-out,scale_150ms_ease-out]!", "opacity-100 scale-100", "opacity-0 scale-95"}
    )
    |> JS.dispatch("hidePopover", to: "##{popover_id}")
    |> JS.pop_focus()
  end

  # Opens the session form with the focus on the form itself, as in Figma no field
  # shows as active until the user picks one.
  defp open_edit(popover_id, parent_id) do
    "discard_draft"
    |> JS.push(value: %{id: parent_id})
    |> JS.show(to: "##{popover_id}")
    |> JS.dispatch("showPopover", to: "##{popover_id}")
    |> JS.focus(to: "##{popover_id}")
  end

  # The hover shared by the row's controls (title, project, work mode and
  # time): a light grey background 28 px high with 8 px on the sides, as wide
  # as the content. The negative margin keeps the row's height.
  defp row_control_styles do
    "-my-1 h-7 rounded px-2 transition-colors hover:bg-grey-100 focus-visible:bg-grey-100"
  end

  @doc """
  Entrance of the session edit popover: it grows and fades in each time it opens, whatever
  opens it, like the dropdowns (`dropdown_panel_styles/0`). The caller sets the origin.
  """
  @spec dropdown_styles() :: String.t()
  def dropdown_styles do
    "transition-[opacity,scale] duration-150 ease-out starting:scale-95 starting:opacity-0 motion-reduce:transition-none"
  end

  @doc """
  Date field of the time tracker's session forms, with the calendar icon from
  Figma. Chromium's own picker button stays, invisible, under the icon so a click
  still opens the picker; Firefox's is cut off by the frame (`time_field_styles/1`).
  """
  @spec date_field(map()) :: Rendered.t()
  attr :field, FormField, required: true
  attr :invalid, :boolean, default: false, doc: "Marks the field with a brick border."

  def date_field(assigns) do
    ~H"""
    <div class="relative">
      <.input
        type="date"
        field={@field}
        class={field_frame_styles(@invalid)}
        input_class={
          [
            # Browsers pad each part of the date and Safari sets its digits tabular, so a
            # wide date ran under the icon: the parts lose their padding and the digits are
            # proportional, as in Figma, with an 8px left padding. The session form's date
            # column is 136px for it. The invisible picker button stays under the icon.
            "pl-2! text-grey-700! max-md:w-full! in-[[data-edit-popover]]:max-lg:w-full! max-md:px-3! in-[[data-edit-popover]]:max-lg:px-3! [&::-webkit-calendar-picker-indicator]:opacity-0 [&::-webkit-datetime-edit]:p-0 [&::-webkit-datetime-edit-fields-wrapper]:p-0 [&::-webkit-datetime-edit-text]:p-0 [&::-webkit-datetime-edit-day-field]:p-0 [&::-webkit-datetime-edit-month-field]:p-0 [&::-webkit-datetime-edit-year-field]:p-0 [&::-webkit-datetime-edit-day-field]:[font-variant-numeric:normal] [&::-webkit-datetime-edit-month-field]:[font-variant-numeric:normal] [&::-webkit-datetime-edit-year-field]:[font-variant-numeric:normal]",
            time_field_styles()
          ]
        }
      />
      <.figma_icon
        name="calendar"
        class="pointer-events-none absolute top-[9px] right-3 size-4 text-grey-700 in-data-edit-popover:max-lg:top-4 max-md:top-4"
      />
    </div>
    """
  end

  @doc "Time field of the time tracker's session forms: centred, without a clock button."
  @spec time_field(map()) :: Rendered.t()
  attr :field, FormField, default: nil
  attr :value, :string, required: true
  attr :invalid, :boolean, default: false, doc: "Marks the field with a brick border."
  attr :rest, :global, include: ~w(name disabled readonly)

  def time_field(assigns) do
    ~H"""
    <.input
      type="time"
      step="60"
      field={@field}
      value={@value}
      class={field_frame_styles(@invalid)}
      input_class={[
        "text-center text-black! max-md:min-w-fit max-md:w-full! in-[[data-edit-popover]]:max-lg:w-full! max-md:px-3! in-[[data-edit-popover]]:max-lg:px-3! max-md:text-left! in-[[data-edit-popover]]:max-lg:text-left! max-md:[&::-webkit-datetime-edit]:justify-start in-[[data-edit-popover]]:max-lg:[&::-webkit-datetime-edit]:justify-start disabled:text-grey-400! [&::-webkit-calendar-picker-indicator]:hidden [&::-webkit-datetime-edit]:flex [&::-webkit-datetime-edit]:justify-center supports-[-moz-appearance:none]:pl-1!",
        time_field_styles()
      ]}
      {@rest}
    />
    """
  end

  # The frame carries the border and clips the field: Chromium hides its picker
  # buttons through a pseudo-element, Firefox offers none, so there the field is
  # widened by its button and the frame cuts the button off. The time then gets a
  # smaller left padding to stay centred.
  defp field_frame_styles(invalid?) do
    [
      "overflow-hidden rounded border bg-white",
      if(invalid?, do: "border-brick-500", else: "border-grey-200 focus-within:border-grey-700")
    ]
  end

  defp time_field_styles do
    "block h-8 max-md:h-[46px]! in-[[data-edit-popover]]:max-lg:h-[46px]! rounded-none! border-0! bg-transparent! text-base/[1.35]! supports-[-moz-appearance:none]:w-[calc(100%+36px)]!"
  end

  attr :field, FormField, required: true

  # Where one of several edited sessions was worked. The option only changes the
  # hidden input; the label follows its value through CSS, as the server renders
  # the form again only after saving.
  defp workplace_select(assigns) do
    assigns = assign(assigns, :list_id, "#{assigns.field.id}-options")

    ~H"""
    <div
      class="group/place group/remote relative max-lg:col-span-full max-lg:mt-4 max-lg:h-6.5"
      phx-click-away={JS.hide(to: "##{@list_id}")}
    >
      <input type="hidden" id={@field.id} name={@field.name} value={to_string(@field.value)} />
      <%!-- Phones: a toggle instead of the list. Whichever button is on top sets the other
      state on the hidden input, which also drives the look of the toggle. --%>
      <.remote_toggle />
      <.button
        :for={remote? <- [true, false]}
        type="button"
        variant="unstyled"
        role="switch"
        aria-checked={to_string(!remote?)}
        phx-click={JS.set_attribute({"value", to_string(remote?)}, to: "##{@field.id}")}
        class={[
          "absolute inset-0 z-10 hidden",
          if(remote?,
            do: "max-lg:group-has-[input[type=hidden][value=false]]/remote:block",
            else: "max-lg:group-has-[input[type=hidden][value=true]]/remote:block"
          )
        ]}
      >
        <span class="sr-only">{gettext("I work from home")}</span>
      </.button>
      <.button
        id={"#{@field.id}-button"}
        type="button"
        variant="unstyled"
        aria-haspopup="listbox"
        phx-click={
          JS.toggle(to: "##{@list_id}", display: "flex") |> JS.focus_first(to: "##{@list_id}")
        }
        class="flex h-[34px] w-full cursor-pointer items-center gap-2.5 rounded border border-grey-200 bg-grey-50 px-3 text-left text-base/[1.35] text-black focus:border-grey-700 focus:outline-hidden max-lg:hidden"
      >
        <span class="min-w-0 flex-1 truncate group-has-[input[value=true]]/place:hidden">
          {pgettext("workplace", "In the office")}
        </span>
        <span class="hidden min-w-0 flex-1 truncate group-has-[input[value=true]]/place:block">
          {pgettext("workplace", "Remotely")}
        </span>
        <.figma_icon name="chevron_down" class="size-4 text-grey-700" />
      </.button>
      <ul
        id={@list_id}
        role="listbox"
        aria-label={gettext("Workplace")}
        phx-hook="ListboxKeys"
        class={[
          "absolute inset-x-0 top-full z-50 mt-1 hidden origin-top flex-col",
          dropdown_panel_styles()
        ]}
      >
        <li :for={{remote?, label} <- work_mode_options()} role="none">
          <%!-- The pick moves the check itself, as the server renders the form again
          only after saving. --%>
          <.dropdown_option
            selected={to_string(@field.value) == to_string(remote?)}
            phx-keydown={JS.hide(to: "##{@list_id}") |> JS.focus(to: "##{@field.id}-button")}
            phx-key="escape"
            phx-click={
              JS.set_attribute({"value", to_string(remote?)}, to: "##{@field.id}")
              |> JS.set_attribute({"aria-selected", "false"}, to: "##{@list_id} [role=option]")
              |> JS.set_attribute({"aria-selected", "true"})
              |> JS.hide(to: "##{@list_id}")
              |> JS.focus(to: "##{@field.id}-button")
            }
          >
            {label}
          </.dropdown_option>
        </li>
      </ul>
    </div>
    """
  end

  # The "I work from home" switch of the phone sheet (Figma "Praca zdalna"): look only, the
  # state comes from the form's inputs (see `workplace_select/1` and `workplace_switch/1`).
  defp remote_toggle(assigns) do
    ~H"""
    <span aria-hidden="true" class="flex items-center gap-3 lg:hidden">
      <span class="relative h-6.5 w-12.25 shrink-0 rounded-full bg-grey-200 transition-colors duration-200 ease-out group-has-[input[type=hidden][value=true],input[type=radio][value=true]:checked]/remote:bg-teal-700 after:absolute after:top-0.75 after:left-0.75 after:size-5 after:rounded-full after:bg-white after:transition-transform after:duration-200 after:ease-out after:content-[''] group-has-[input[type=hidden][value=true],input[type=radio][value=true]:checked]/remote:after:translate-x-5.75"></span>
      <span class="text-sm text-grey-700">{gettext("I work from home")}</span>
    </span>
    """
  end

  attr :label, :string, required: true
  attr :class, :any, default: nil
  slot :inner_block, required: true

  # A field with its own caption above it on phones (Figma "Data", "Od", "Do"); on wider
  # screens the captions are the columns' headers and the wrapper disappears.
  defp mobile_field(assigns) do
    ~H"""
    <div class={["max-lg:flex max-lg:flex-col max-lg:gap-1 lg:contents", @class]}>
      <span class="role-label lg:hidden">{@label}</span>
      {render_slot(@inner_block)}
    </div>
    """
  end

  # "Project · Monday, 16.11 · 2 sessions": under the title of the phone sheet.
  defp sheet_subtitle(project, session, count) do
    day = TimeFormatter.format_date(DateTime.to_date(session.start_datetime), "EEEE, dd.MM")

    [
      project && project.name,
      day,
      if(count > 1, do: ngettext("%{count} session", "%{count} sessions", count))
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  attr :name, :string, required: true
  attr :remote, :boolean, required: true

  # Where a single edited session was worked, styled like the switch in the inbox.
  defp workplace_switch(assigns) do
    ~H"""
    <div
      role="radiogroup"
      aria-label={gettext("Workplace")}
      class="group/remote mr-auto flex items-center gap-0.5 rounded-sm bg-grey-100 p-0.5 max-lg:relative max-lg:order-first max-lg:w-full max-lg:gap-0 max-lg:rounded-none max-lg:bg-transparent max-lg:p-0"
    >
      <.remote_toggle />
      <label
        :for={{remote?, label} <- work_mode_options()}
        class={[
          "cursor-pointer max-lg:absolute max-lg:inset-0 max-lg:z-10 max-lg:hidden",
          if(remote?,
            do: "max-lg:group-has-[input[type=radio][value=false]:checked]/remote:block",
            else: "max-lg:group-has-[input[type=radio][value=true]:checked]/remote:block"
          )
        ]}
      >
        <input
          type="radio"
          name={@name}
          value={to_string(remote?)}
          checked={@remote == remote?}
          class="peer sr-only"
        />
        <span class="flex items-center rounded-xs px-2.5 py-1 text-sm font-medium whitespace-nowrap text-grey-600 transition-colors peer-checked:bg-white peer-checked:text-black peer-focus-visible:outline-2 peer-focus-visible:outline-(--focus-ring) hover:text-grey-900 max-lg:sr-only">
          {label}
        </span>
      </label>
    </div>
    """
  end

  attr :split, :map, required: true
  attr :form_field, FormField, required: true
  attr :active_projects, :list, required: true
  attr :projects_by_id, :map, required: true
  attr :suggestions, :list, required: true

  # Name and project of the task the session is split off into. Nothing is saved before
  # "Save": the name reaches the server on change, the project and a picked task as events.
  defp split_fields(assigns) do
    assigns =
      assign(assigns,
        title_id: "split-title-#{assigns.split.id}",
        projects_id: "split-project-options-#{assigns.split.id}"
      )

    ~H"""
    <div class="col-span-3 col-start-2 flex flex-col gap-1 max-lg:col-span-full max-lg:col-start-1">
      <label for={@title_id} class="px-1 role-label">
        {gettext("New task name")}
      </label>
      <%!-- Tasks of the same day show while the field has focus; picking one moves the
      session there. --%>
      <div class="group/split-name relative">
        <input
          id={@title_id}
          type="text"
          name={@form_field.name <> "[title]"}
          value={@split.title}
          placeholder={gettext("Task name")}
          phx-change="split_change"
          phx-debounce="300"
          phx-hook="FocusOnMount"
          data-caret="end"
          autocomplete="off"
          aria-invalid={to_string(@split.error != nil)}
          class={[
            "block h-[34px] w-full rounded border bg-white px-3 text-base/[1.35] text-black placeholder:text-grey-400 focus:ring-0 focus:outline-none",
            if(@split.error,
              do: "border-brick-500",
              else:
                "border-grey-200 focus:border-rust-300 focus:shadow-[inset_0_0_0_1px_var(--color-rust-300)]"
            )
          ]}
        />
        <div
          :if={@suggestions != []}
          role="listbox"
          aria-label={gettext("Move to a task from this day")}
          class={[
            "absolute inset-x-0 top-full z-50 mt-1 hidden origin-top flex-col group-focus-within/split-name:flex",
            dropdown_panel_styles()
          ]}
        >
          <p class="px-3 pt-2 pb-1 role-caps">
            {gettext("Move to a task from this day")}
          </p>
          <%!-- tabindex keeps Safari from dropping the field's focus, and the list with it,
          before the click lands. --%>
          <.button
            :for={{title, project_id} <- @suggestions}
            type="button"
            variant="unstyled"
            role="option"
            aria-selected="false"
            tabindex="0"
            phx-click={JS.push("pick_split_task", value: %{title: title, project_id: project_id})}
            class="flex min-h-9 w-full cursor-pointer items-center justify-between gap-4 rounded-sm px-3 text-left text-sm whitespace-nowrap text-black hover:bg-grey-200 focus-visible:bg-grey-200 focus-visible:outline-none"
          >
            <span class="min-w-0 truncate">{title}</span>
            <span :if={@projects_by_id[project_id]} class="shrink-0 text-grey-600 uppercase">
              {@projects_by_id[project_id].name}
            </span>
          </.button>
        </div>
      </div>
      <p :if={@split.error} class="text-xs font-medium text-brick-700">{@split.error}</p>
    </div>

    <div class="flex flex-col gap-1 self-start max-lg:col-span-full max-lg:col-start-1">
      <p class="px-1 text-sm role-secondary">{gettext("Project")}</p>
      <div class="relative" phx-click-away={JS.hide(to: "##{@projects_id}")}>
        <.button
          id={"#{@projects_id}-button"}
          type="button"
          variant="unstyled"
          aria-haspopup="listbox"
          phx-click={
            JS.toggle(to: "##{@projects_id}", display: "flex")
            |> JS.focus_first(to: "##{@projects_id}")
          }
          class="flex h-[34px] w-full cursor-pointer items-center gap-2.5 rounded border border-grey-200 bg-grey-50 px-3 text-left text-base/[1.35] text-black focus:border-grey-700 focus:outline-hidden"
        >
          <span class="min-w-0 flex-1 truncate">
            {case @projects_by_id[@split.project_id] do
              nil -> gettext("Select")
              project -> project.name
            end}
          </span>
          <.figma_icon name="chevron_down" class="size-4 text-grey-700" />
        </.button>
        <ul
          id={@projects_id}
          role="listbox"
          aria-label={gettext("Project")}
          phx-hook="ListboxKeys"
          class={[
            "absolute top-full right-0 z-50 mt-1 hidden max-h-60 w-max min-w-full origin-top-right flex-col overflow-auto",
            dropdown_panel_styles()
          ]}
        >
          <li :for={project <- @active_projects} role="none">
            <.dropdown_option
              selected={project.id == @split.project_id}
              title={project.name}
              phx-keydown={JS.hide(to: "##{@projects_id}") |> JS.focus(to: "##{@projects_id}-button")}
              phx-key="escape"
              phx-click={
                JS.push("split_project", value: %{project_id: project.id})
                |> JS.hide(to: "##{@projects_id}")
                |> JS.focus(to: "##{@projects_id}-button")
              }
            >
              {project.name}
            </.dropdown_option>
          </li>
        </ul>
      </div>
    </div>
    """
  end

  # Folds the split-off block first and only then drops it on the server: LiveView holds
  # the patch until the transition has run, so the fields stay while the block closes.
  defp close_split(id) do
    {"data-closing", ""}
    |> JS.set_attribute(to: "#split-block-#{id}")
    |> JS.transition("", to: "#split-block-#{id}", time: 250)
    |> JS.push("cancel_split")
  end

  # Opening and closing the split-off block: its background, padding and the new task's
  # row move together, starting at once and settling softly.
  defp split_transition_styles,
    do: "transition-[background-color,padding,row-gap,grid-template-rows] duration-250 ease-out"

  # Other tasks of the session's day, one entry per title (Figma 23): all of them while
  # the name is empty, those containing it once typed, none while it is still the
  # task's own name.
  defp split_suggestions(%{title: title, task_title: title}, _day_tasks), do: []

  defp split_suggestions(split, day_tasks) do
    query = split.title |> String.trim() |> String.downcase()

    day_tasks
    |> Enum.map(&{hd(&1).title, hd(&1).project_id})
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.reject(fn {title, _project_id} -> title in [split.task_title, split.title] end)
    |> Enum.filter(fn {title, _project_id} -> String.contains?(String.downcase(title), query) end)
  end

  defp session_label_styles, do: "line-clamp-1 text-sm font-medium text-grey-700 lg:line-clamp-none lg:whitespace-nowrap"

  defp trash_icon_styles, do: "size-6 text-grey-500 transition-colors hover:text-grey-700"

  attr :field, FormField, required: true

  defp title_input(assigns) do
    ~H"""
    <input
      id={@field.id}
      name={@field.name}
      value={@field.value}
      class={
        text_like_input_styles([
          "-my-1! ml-0! h-7 max-w-full truncate px-2! py-0! text-sm/7 text-grey-900 hover:bg-grey-100! focus:bg-grey-100! focus-visible:outline-none",
          "max-md:absolute max-md:top-[-6px] max-md:-left-2 max-md:my-0! max-md:h-[calc(100%+12px)] max-md:w-[calc(100%+0.5rem)] max-md:max-w-none max-md:opacity-0 max-md:focus:opacity-100"
        ])
      }
      style="field-sizing: content;"
      phx-debounce="300"
    />
    """
  end

  def format_time(nil), do: gettext("ongoing")

  # A draft keeps the field's text as typed.
  def format_time(time) when is_binary(time), do: time

  def format_time(%Time{} = time), do: Calendar.strftime(time, "%H:%M")
  def format_time(%DateTime{} = datetime), do: Calendar.strftime(datetime, "%H:%M")

  defp overnight_session?(session) do
    with %Date{} = start_date <- to_date(session[:date].value),
         %Date{} = end_date <- to_date(session[:end_date].value) do
      Date.before?(start_date, end_date)
    end
  end

  # A draft keeps dates as the field's text.
  defp to_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _reason} -> nil
    end
  end

  defp to_date(value), do: value
end
