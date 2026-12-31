# UI Components API Reference

Complete reference for Clubhouse 3 UI component helpers. See also: [Form Helper](form_helper.md), [Design Guide](DESIGN-GUIDE.md)

**Quick Links:**
- [Layout Components](#layout-components)
- [Data Display](#data-display)
- [Forms](#forms)
- [Interactive Components](#interactive-components)
- [Notifications](#notifications)
- [Utilities](#utilities)

---

## Layout Components

### hero_panel

**File:** `app/helpers/ui_components/ui_hero_panel_helper.rb`

```ruby
hero_panel(icon:, id: nil, heading_level: :h2, title: nil, description: nil, back_to: nil, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `icon:` | String | required | FontAwesome icon name |
| `id:` | String | auto-generated | Unique ID for accessibility |
| `heading_level:` | Symbol | `:h2` | Heading level (`:h1` or `:h2`) |
| `title:` | String | `nil` | Plain-text title (block slot for rich titles) |
| `description:` | String | `nil` | Plain-text description — **one sentence** on what the page does (the person page's identity strip excepted) |
| `back_to:` | Symbol/Array/String | `nil` | `:dashboard`, `[label, path]`, or an already-rendered link |

Simple pages need no block:

```ruby
hero_panel icon: "ticket", heading_level: :h1, id: "ticket-header",
           title: "Event ticket",
           description: "Claim your ticket to use it this year, or bank it for a future event.",
           back_to: ["Tickets & Provisions", me_tickets_path]
```

**Builder Methods** (for stats, progress, year selector, or rich title/description):

```ruby
hero_panel(icon: "calendar") do |panel|
  panel.title { "Page Title" }
  # description is one sentence -- longer explanations and instructions belong in
  # the main content. See design-rules > Hero Panel Description Rule.
  panel.description { "Description text" }
  panel.back_to { link_to "Back", path }
  panel.year_selector(year: @year, years: years_array)
  # hero_stats requires an approved plan -- default is a ui_stat_box row in the
  # main body. See design-rules > Hero Panel Stats Approval Workflow.
  panel.hero_stats do
    panel.stat_badge("Label", "Value", color: :default)
  end
  panel.progress(completed: 8, total: 10, start_label: "Tasks")
  panel.progress_status { "Custom status content" }
end
```

### ui_section

**File:** `app/helpers/ui_components/ui_section_helper.rb`

```ruby
ui_section(title = nil, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | `nil` | Section title |
| `badge:` | String | `nil` | Badge content, beside the title inside the heading element; `"0"` reads "none" |
| `badge_color:` | Symbol | `:secondary` | Badge color variant |
| `icon:` | String | `nil` | FontAwesome icon name |
| `icon_type:` | Symbol | `:regular` | Icon style |
| `edit_link:` | String | `nil` | Path for edit button; the link's accessible name is "Edit <title>" |
| `link:` | SafeBuffer | `nil` | A rendered link at the header's right edge, in place of `edit_link:` |
| `action:` | Hash | `nil` | `{ partial:, locals: }` rendered at the header's right edge, for more than one control (a `button_row`); `edit_link:` wins when both are given |
| `body_class:` | String | `nil` | Additional classes for body |
| `class:` | String | `nil` | Additional classes for container |
| `id:` | String | `nil` | HTML id attribute |

### ui_section_title

**File:** `app/helpers/ui_components/ui_section_helper.rb`

```ruby
ui_section_title(title = nil, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | `nil` | Title text (or use block) |
| `badge:` | String | `nil` | Badge content, beside the title inside the heading element; `"0"` reads "none" |
| `badge_color:` | Symbol | `:secondary` | Badge color variant |
| `class:` | String | `nil` | Additional CSS classes |

### ui_subheading

**File:** `app/helpers/ui_components/ui_section_helper.rb`

```ruby
ui_subheading(title = nil, &block)
```

An `<h3>` one level under a `ui_section_title`: a group of rows, a month of sessions. Takes
the title as a string, or as a block when a badge or a muted span sits beside it. No options.

```erb
<%= ui_subheading "April" %>
<%= ui_subheading do %>
  <%= group_meta[:title] %>
  <%= ui_badge rows.size.to_s, group_meta[:badge_color] %>
<% end %>
```

### ui_card

**File:** `app/helpers/ui_components/ui_card_helper.rb`

```ruby
ui_card(options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `shadow:` | Symbol | `:xs` | Shadow size (`:xs`, `:sm`, `:md`, `:lg`, `:xl`, `:none`) |
| `width:` | Integer | `nil` | Custom width in pixels |
| `height:` | Integer | `nil` | Custom height in pixels |
| `class:` | String | `nil` | Additional CSS classes |

### ui_card_image

**File:** `app/helpers/ui_components/ui_card_helper.rb`

```ruby
ui_card_image(options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `image:` | String | `nil` | Path to image |
| `alt:` | String | `""` | Alt text for image |
| `width:` | Integer | `nil` | Custom width in pixels |
| `height:` | Integer | `nil` | Custom height in pixels |
| `class:` | String | `nil` | Additional CSS classes |

### ui_card_body

**File:** `app/helpers/ui_components/ui_card_helper.rb`

```ruby
ui_card_body(options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `class:` | String | `nil` | Additional CSS classes |

### ui_card_title

**File:** `app/helpers/ui_components/ui_card_helper.rb`

```ruby
ui_card_title(title, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | required | Title text |
| `size:` | Symbol | `:lg` | Title size (`:sm`, `:md`, `:lg`, `:xl`) |
| `heading_level:` | Symbol | `nil` | Renders the title as this heading (`:h2`, `:h3`, `:h4`) instead of a `div` |
| `class:` | String | `nil` | Additional CSS classes |

### ui_card_section

**File:** `app/helpers/ui_components/ui_card_helper.rb`

```ruby
ui_card_section(title, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | required | Section title |
| `class:` | String | `nil` | Additional CSS classes |

### ui_card_footer

**File:** `app/helpers/ui_components/ui_card_helper.rb`

```ruby
ui_card_footer(options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `class:` | String | `nil` | Additional CSS classes |

### ui_accent_card

**File:** `app/helpers/ui_components/ui_accent_card_helper.rb`

```ruby
ui_accent_card(title = nil, variant: :primary, icon: nil, icon_type: :solid, badge: nil,
               heading_level: nil, options: {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | `nil` | Card title |
| `variant:` | Symbol | `:primary` | Color variant (`:success`, `:warning`, `:error`, `:info`, `:primary`, `:secondary`) |
| `icon:` | String | `nil` | FontAwesome icon name |
| `icon_type:` | Symbol | `:solid` | Icon style |
| `badge:` | String | `nil` | Badge HTML content |
| `heading_level:` | Symbol | `nil` | Title as a heading (`:h2`, `:h3` or `:h4`), looking the same; `nil` keeps a div. Anything else raises `ArgumentError` |
| `options:` | Hash | `{}` | HTML options (`:id`, `:class`, `:aria`, `:data`) |

A title that labels the card's content takes `heading_level:` one below the nearest heading above
the card, so a screen reader can move from card to card: `:h3` for a dashboard step under its
group's `<h2>` or a card inside a `ui_section`, `:h2` for a card at page level. A notice, tip or
banner keeps the div.

### ui_text_box

**File:** `app/helpers/ui_components/ui_text_box_helper.rb`

```ruby
ui_text_box(max_height: nil, label: nil, class: nil, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `max_height:` | String | `nil` | A Tailwind scale class (`"max-h-48"`, `"max-h-64"`); the box scrolls past it |
| `label:` | String | `nil` | The scrolling box's accessible name, for keyboard and screen-reader users |
| `class:` | String | `nil` | Additional CSS classes |

A bordered, tinted, padded box for a block of text (a message preview, a prologue). A scrolling box
is a keyboard stop (`tabindex="0"`, `role="region"`, `aria-label` from `label:`) with the focus ring;
`max_height:` without `label:` raises.

### page_title

**File:** `app/helpers/page_layout_helper.rb`

```ruby
page_title(title, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | required | Page title text |
| Block | - | `nil` | Optional back link content |

### year_selector

**File:** `app/helpers/page_layout_helper.rb`

```ruby
year_selector(year, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `year` | Integer | `current_year` | Selected year |
| `years:` | Array | auto-generated | Array of available years |
| `min_year:` | Integer | `1998` | Minimum year |
| `skip_pandemic:` | Boolean | `false` | Skip 2020, 2021 |
| `include_all:` | Boolean | `false` | Add "All" option |

### year_selector_compact

**File:** `app/helpers/page_layout_helper.rb`

```ruby
year_selector_compact(year, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `year` | Integer | `current_year` | Selected year |
| `years:` | Array | auto-generated | Array of available years |

---

## Data Display

### ui_table

**File:** `app/helpers/table_helper.rb`

```ruby
ui_table(full_width: false, striped: true, responsive: true, caption: nil, **options, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `full_width:` | Boolean | `false` | Table spans full width; otherwise its box fits its content, capped at its parent (wider content scrolls inside it) |
| `striped:` | Boolean | `true` | Alternating row backgrounds |
| `responsive:` | Boolean | `true` | Below `lg`, each row folds into a card of labeled fields; `false` keeps a plain table |
| `caption:` | String | `nil` | Table caption for accessibility |
| `class:` | String | `nil` | Additional CSS classes |

**Builder Methods:**

```ruby
ui_table do |t|
  t.header do
    t.heading "Name"
    t.heading "Hours", right: true
  end
  t.body do
    @items.each do |item|
      t.row do
        t.cell item.name
        t.cell item.hours, right: true
      end
    end
  end
end
```

**Table Builder Methods:**
- `header(&block)` - Table header section
- `heading(value = nil, right: false, center: false, **options, &block)` - Header cell
- `body(&block)` - Table body section
- `row(**options, &block)` - Table row
- `row_header(value = nil, **options, &block)` - Row header cell (th in tbody)
- `cell(value = nil, right: false, center: false, **options, &block)` - Data cell
- `detail_row(id:, colspan: nil, label: nil, **options, &block)` - Expandable detail row

**Pinned header:** in a bounded pane (`container_class: "lg:max-h-[70vh] lg:overflow-y-auto"`), pass `t.header class: TableHelper::PINNED_HEADER_CLASSES` so the column names stay put while the rows scroll. In use on People Search and Salesforce Query.

**Sorting in the browser:** `salesforce_query_heading(t, column, numeric:)` (`app/helpers/admin/salesforce_query_helper.rb`) renders a `th` whose button drives `table_sort_controller.js`; a cell sorts by `data-sort-value` when it has one. Only for rows the server cannot fetch again — see DESIGN-GUIDE > Client-Side Sortable Headings. Extract the heading into the table builder when a second page needs it.

### Expandable detail rows

`detail_row` renders a full-width row that opens beneath its summary row — for
columns whose content is too tall or too wide to sit in the table but which
explain something the summary row already states. It starts closed; pair it with
a `button_action ... controller: "toggle"` control pointing at the same id.

```erb
<%= ui_table striped: false do |t| %>
  <%= t.header do %>
    <%= t.heading "Callsign" %>
    <%= t.heading "Eligible" %>
    <%= t.heading "Why" %>
  <% end %>
  <%= t.body do %>
    <% @rows.each do |row| %>
      <%= t.row do %>
        <%= t.row_header row.callsign %>
        <%= t.cell row.eligible %>
        <%= t.cell do %>
          <%= button_action "Details", :ghost, controller: "toggle",
                            icon: "chevron-down", icon_type: :solid,
                            aria: { controls: dom_id(row), expanded: "false" },
                            data: { toggle_dom_id_value: dom_id(row) } %>
        <% end %>
      <% end %>
      <%= t.detail_row id: dom_id(row), label: row.callsign do %>
        <%# the tall content that used to be a column %>
      <% end %>
    <% end %>
  <% end %>
<% end %>
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `id:` | String | required | DOM id the toggle control points at |
| `colspan:` | Integer | heading count | Only pass this if the header's `th` count is not the column count |
| `label:` | String | `nil` | Names the row on mobile only. Pass it unless the table is `responsive: false` |

**Two things the helper handles that hand-rolled markup gets wrong:**

- **`colspan` defaults to the table's own heading count**, so adding or removing
  a column cannot leave detail rows under-spanning.
- **The detail cell is excluded from the responsive label scheme.** Mobile
  `data-label`s are matched to headings by cell index, so a cell spanning every
  column would otherwise inherit the *first* heading's label and read
  "Callsign: Teams…" on a phone.

**Pass `striped: false` on any table using detail rows.** `table-row-striped` is
`:nth-child(even)` — a hidden detail row still counts, so with
two rows per record every summary row lands on the same parity and the stripes
stop telling records apart.

In use on `/vehicles/paperwork` and `/mentoring/convert-prospectives`.

### Responsive ui_table

`ui_table` is responsive by default (since 2026-10-03): it keeps a native
`<table>` on desktop (columns auto-size to their widest content) while each row
becomes a card of labeled fields below the `lg` breakpoint (1024px). Mobile labels are read from `data-label`
attributes the helper auto-derives from the column headings.

The fields inside the card wrap to the width available rather than stacking
unconditionally: one per line on a phone, three or four on a tablet, two lines
instead of eight just under 1024px. A field holding free text outgrows the
others and takes a line of its own. No second breakpoint is involved.

```ruby
ui_table(full_width: true, striped: true, caption: "People") do |t|
  t.header do
    t.heading "Name", width: "200px"
    t.heading "Status"
  end
  t.body do
    @items.each do |item|
      t.row do
        t.row_header item.name
        t.cell item.status
      end
    end
  end
end
```

The responsive layout has no sub-modes — stacking to labeled cards is the only
behavior; `responsive: false` turns it off. Unrecognized keywords (`mode:` and friends) are not options; they land
in `**options` and are emitted as raw attributes on the `<table>` element.

**Responsive Table Builder Methods:**
- `header(&block)` - Table header section
- `heading(value = nil, right: false, center: false, width: nil, **options, &block)` - Header cell
- `body(&block)` - Table body section
- `row(**options, &block)` - Table row
- `row_header(value = nil, **options, &block)` - Row header cell
- `cell(value = nil, right: false, center: false, **options, &block)` - Data cell

### filter_bar

**File:** `app/helpers/ui_components/filter_bar_helper.rb`

**PREFERRED:** Use `filter_bar` whenever a table (or list) page offers user-adjustable filters. It is the standard pattern on filtered index pages (e.g., Action Logs, Slots by Position, Asset Management).

```ruby
filter_bar(chips: [], clear_url: nil, count: nil, id: "filter-bar",
           url: nil, model: nil, scope: nil, open: false,
           toggle_label: "Filters", toggle_icon: "filter", leading: nil, actions: nil, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `chips:` | Array | `[]` | One `{ label:, url: }` hash per active filter; the URL is a plain GET link that drops that one filter. A chip without a `url:` states a setting at its default (People Location Map's "Within 50 Miles"): no ✕, and neither the badge nor "Clear all filters" counts it |
| `clear_url:` | String | `nil` | Target for "Clear all filters"; rendered only while removable chips exist |
| `count:` | String | `nil` | Result summary shown at the end of the bar (e.g., `"Showing 9 of 27 slots"`) |
| `id:` | String | `"filter-bar"` | DOM id; panel id is derived as `"#{id}-panel"` |
| `url:` | String | `nil` | When given, the panel holds the standard filter GET form itself — `ui_form(model, url, scope:, method: :get, local: true, no_error_summary: true)` — and the block receives the form builder |
| `model:` | Object | `nil` | Form model passed to `ui_form` (with `url:`) |
| `scope:` | String/Symbol | `nil` | Param scope passed to `ui_form` (with `url:`) |
| `open:` | Boolean | `false` | Draw the form on the page, under the row, with no button and no slide-out — for a page with nothing to show until its form is filled in (People Search) |
| `toggle_label:` | String | `"Filters"` | Text on the button, before the active-count badge, and the slide-out's title |
| `toggle_icon:` | String | `"filter"` | Icon on the button — a panel that is a search form rather than a filter can pick an icon that says so (e.g. `"sliders"`) |
| `leading:` | String/Array | `nil` | Markup for the start of the row, before the button — the control that picks what the page reports on (the Shift Lead Report's shift select) |
| `actions:` | String/Array | `nil` | Markup for the far end of the row, right-aligned — the page's Export CSV `button_link`, or an Array of them. Blank entries render nothing, so a page passes its own visibility rule inline |
| `&block` | Block | required | The filter fields and their Apply submit; without `url:` it provides the whole panel, form included. Raises `ArgumentError` without it |

Renders a slim always-visible row — a "Filters" button with an
active-count badge, one removable chip per applied filter, a clear-all link,
a result count, and the page's trailing actions — plus the slide-out the button
opens, holding the page's filter form. The slide-out is 28rem wide at most, so
`components/filter-panel.css` stacks each `form_row` in it and fits
`common/checkbox_grid` to its width: lay the fields out as on any page, but do
not count on `lg:` for columns of your own.

```erb
<%= filter_bar id: "action-log-filters",
               chips: action_log_filter_chips(@form),
               clear_url: admin_action_logs_path,
               count: "Showing #{@logs.size} entries",
               url: admin_action_logs_path, model: @form, scope: "filter" do |f| %>
  <%# filter fields + Apply submit (e.g. f.submit "Apply Filters", variant: :secondary) %>
<% end %>
```

**The page's CSV export goes in `actions:`**, not in a `button_row` of its own
above or below the bar. The export is scoped by the filters, so it belongs to
the control that sets them. Use `export_csv_link`, which carries the variant and
icon; the 36px floor comes from `btn-sm` itself (accessibility.css), so no call
site spells it. A page whose export is conditional passes the condition inline;
blank renders no container:

```erb
<%= filter_bar id: "vehicle-registry-filters",
               chips: ..., clear_url: ..., count: ..., url: ...,
               actions: (button_link("Export CSV", :secondary,
                                     vehicles_registry_index_path(@index_params.merge(format: :csv)),
                                     icon: "file-csv", icon_type: :solid) if @result.any?) do |f| %>
  <%# filter fields + Apply submit %>
<% end %>
```

An export whose file is the whole year rather than the filtered view still
rides the bar — one home for the export beats two — and says so in its label
("Export All to CSV"). A second export describing a *different* table on the
page (order lines, size counts) stays beside that table.

Chip-building convention: a small view helper per page (e.g.,
`action_log_filter_chips`) that returns one chip per active filter, each URL
being the current page's params minus that filter. Build the array with the
shared `filter_chips` helper — it handles the label/drop-one-filter loop:

```ruby
def my_filter_chips(year)
  active = params.permit(:status, :kind).to_h.symbolize_keys.compact_blank

  filter_chips(active, { status: "Status", kind: "Kind" }) do |remaining|
    my_index_path(remaining.merge(year:))
  end
end
```

`filter_chips(active, labels, value_label: nil, &url)` maps a `{key => value}`
hash of active filters to the chips array; the block receives the remaining
filters (that entry dropped) plus the dropped key and returns the chip URL.
Pass `value_label:` (a callable of `key, value`) when raw values need
humanizing. `FilterBarHelper::ALL_FILTER_OPTION` (`["All", "all"]`) is the
shared "show everything" select choice; treat `"all"` values as inactive.

Three select-option builders live alongside it, so filtered pages don't
re-implement them:

```ruby
filter_status_options(status_counts, matching: nil)  # [["All","all"], ["Retired (9)","retired"], ...]
filter_signed_up_options                             # [["All","all"], ["Yes","yes"], ["No","no"]]
filter_select_options(labels)                        # [["All","all"], ["Trained","trained"], ...]
```

`filter_select_options` takes the same `{value => label}` hash the page's
chips label those values with, so an option and the chip it sets read alike.

`filter_status_options` takes a `{status => count}` hash and offers only the
statuses the list actually holds, commonest first, ties broken by name. Pass
`matching:` — a second `{status => count}` hash — when the page's other filters
mean a choice would deliver fewer people than the list holds: a select
navigates, so its counts must promise the roster the choice delivers. Ordering
still comes from `status_counts`, so options don't reshuffle as other filters
change, and a status narrowed to no one is still offered, reading `(0)`.

`filter_signed_up_options` renders the tri-state whose values
`SignedUpFilterConcern` accepts; use the two together so the offered set and
the accepted set cannot drift.

### ui_pager

**File:** `app/helpers/ui_components/ui_pager_helper.rb`

```ruby
ui_pager(meta, noun: nil, summary: nil, **options) { |page| url_of_that_page }
```

Where a page of a paged list sits in the whole set ("Page 2 of 7 · 640 messages"),
beside Previous Page and Next Page. A button with no page to go to stays on
screen as a disabled `button_action`, so the pair never moves; the other is a
`button_link`. The block is called only for a page that exists, and returns
that page's URL with the filters carried along.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `meta` | Pagy, Hash | required | The list's Pagy object, offset or countless, or its numbers as `{ page:, total_pages:, total: }`. A hash that also carries `has_previous_page:` / `has_next_page:` has those decide the buttons instead of the page arithmetic, as a Pagy object's own `previous` / `next` do |
| `noun:` | String | `nil` | What the list holds, singular: `"message"` reads "640 messages". The line writes thousands with commas ("Page 1 of 1,235 · 123,456 requests"). Only for a counted list: required unless `summary:` is given, and refused for a countless Pagy |
| `summary:` | String | `nil` | Replaces the whole line, for a page that words it differently: an estimated total, or one never counted (a countless Pagy) |
| `class:` | String | `nil` | Additional CSS classes on the wrapper |

```erb
<%# Built once, shown above the table and again below it. %>
<% pager = ui_pager(@pagy, noun: "request") { |page| admin_request_logs_path(@form.query_params(page:)) } %>

<%# An estimated total: no "of N", and the meta's has_next_page decides Next. %>
<% pager = ui_pager(@meta, summary: action_log_pager_summary(@meta)) { |page| admin_action_logs_path(@form.query_params(page:)) } %>
```

Where a filter or a stale page number can empty the table while the list still
holds rows, render the lower pager outside the empty-state branch so the reader
has a way back. A page whose line reads differently passes `summary:` rather
than getting its own pager helper.

Pagy answers a page past the last with an empty page. A list that shows its
last page instead pages again at `pagy.last`, passing `count: pagy.count` so
it does not count twice (`RequestLog.find_for_query`).

### ui_stat_box

**File:** `app/helpers/ui_components/ui_stat_box_helper.rb`

```ruby
ui_stat_box(value, label, variant: :secondary, icon: nil, icon_type: :solid, size: :md, **options)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `value` | String | required | Metric value to display |
| `label` | String | required | Metric label |
| `variant:` | Symbol | `:secondary` | Color variant (`:success`, `:warning`, `:error`, `:secondary`) |
| `icon:` | String | `nil` | FontAwesome icon name |
| `icon_type:` | Symbol | `:solid` | Icon style |
| `size:` | Symbol | `:md` | Size variant (`:sm`, `:md`, `:lg`) |
| `class:` | String | `nil` | Additional CSS classes |
| `aria:` | Hash | `nil` | ARIA attributes |

### ui_stat_link

**File:** `app/helpers/ui_components/ui_stat_box_helper.rb`

```ruby
ui_stat_link(url, aria_label:, active: false, **options, &block)
```

A `ui_stat_box` that is also a link, for a tile that filters or drills into
what it counts. The block is the box. Never hand-roll the `link_to`: a bare
anchor draws the global link underline through the count and the label, and
turning that off takes the link's focus outline with it, which this replaces
with a focus ring.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `url` | String | required | Where the tile leads |
| `aria_label:` | String | required | The link's name. It replaces the box's text for a screen reader, so it carries the count |
| `active:` | Boolean | `false` | Rings the tile whose filter is showing. That ring has no offset and the focus ring does, so the two read apart |
| `class:` | String | `nil` | Additional CSS classes on the link |

```erb
<%= ui_stat_row do %>
  <%= ui_stat_link swag_distribution_url(category: "shirt"),
                   aria_label: "#{count} shirts — show recipients" do %>
    <%= ui_stat_box count.to_s, "Shirts" %>
  <% end %>
<% end %>
```

### ui_stat_row

**File:** `app/helpers/ui_components/ui_stat_row_helper.rb`

```ruby
ui_stat_row(**options, &block)
```

The container a page's summary metrics sit in. Wraps `ui_stat_box` tiles in a
flex row that tightens one gap step below `lg` so a phone fits more than one
tile per line.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `class:` | String | `nil` | Additional CSS classes |
| `id:` | String | `nil` | Element id, for a turbo-stream target |

```erb
<%= ui_stat_row do %>
  <%= ui_stat_box @people.size.to_s, "People", icon: "users", icon_type: :solid %>
  <%= ui_stat_box @flagged.to_s, "Flagged",
                  variant: @flagged.positive? ? :warning : :secondary,
                  icon: "triangle-exclamation", icon_type: :solid %>
<% end %>
```

Never hand-roll this wrapper. A stat row that needs a grid instead of a wrapping
row is a different pattern and needs approval per `design-rules`.

### ui_badge

**File:** `app/helpers/ui_components/badge_helper.rb`

```ruby
ui_badge(text, variant, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `text` | String | required | Badge text |
| `variant` | Symbol | required | Color variant (`:primary`, `:secondary`, `:success`, `:warning`, `:error`) |
| `icon:` | String | `nil` | FontAwesome icon name |
| `icon_type:` | Symbol | `:solid` | Icon style |
| `size:` | String | `"xs"` | Text size (`"xs"`, `"sm"`, `"base"`); `"md"` is not a Tailwind text size |
| `class:` | String | `nil` | Additional CSS classes |
| `aria:` | Hash | `nil` | ARIA attributes |

### person_status_badge / person_status_exception_badges

**File:** `app/helpers/person/statuses_helper.rb`

The app-wide vocabulary for rendering a person's status. Never build a per-page status → variant map;
see DESIGN.md's One-Status-Vocabulary Rule for the four standings and their colors.

```ruby
person_status_badge(status, size: "sm")            # always renders; "active" is plain text
person_status_exception_badges(status, size: "base") # [] for "active", else [badge]
person_status_label(person)                        # person_status_badge(person.status)
person_status_standing(status)                     # :norm | :pipeline | :reduced | :context | :anomaly
person_status_norm?(status)
```

Use `person_status_badge` in a table with a dedicated Status column. Use
`person_status_exception_badges` for a roster row (`ui_drill_down_row`'s `badges:`) where status is
incidental and nearly every row reads `active`.

### ui_drill_down_row

**File:** `app/helpers/ui_components/ui_drill_down_row_helper.rb`

One row of an index that drills down into a detail page: a full-width clickable box with a
headline on the left and a chevron on the right. Used by the slots, position credits, swag, and
available sign-ups index pages.

```ruby
ui_drill_down_row(url, title, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `url` | String | required | Destination for the row link |
| `title` | String | required | Headline text (raises `ArgumentError` if blank) |
| `meta:` | String | `nil` | Secondary segment after the title, e.g. `pluralize(count, "slot")` |
| `figures:` | Array | `nil` | `[[count, label], ...]` set as a ledger beside the headline; Integer counts, never with `meta:` — see below |
| `badges:` | String/Array | `nil` | Rendered `ui_badge` markup; nils are ignored so a conditional badge needs no `if` |
| `blocked:` | Boolean | `false` | Renders a row that cannot be followed — see below |
| `icon:` | String | `"arrow-right"` | FontAwesome icon for the chevron (defaults to `"ban"` when blocked) |
| `class:` | String | `nil` | Additional CSS classes on the link |

Any other options pass through to `link_to`. The block renders a second line below the
headline — a reason the row is unavailable, for example.

The headline reads "Title • meta • badge", each segment optional and separated by bullets.
Pass badges already rendered so each caller keeps its own variant and icon; give them
`size: "base"` so they sit correctly in the `text-lg` headline.

`figures:` is for a count that splits: the pairs render as a ledger beside the headline
("0 upcoming" then "3 past", no separator), each numeral in a fixed right-aligned cell so the
figures line up down the list, and a zero set lighter so the eye lands on what is still owed.
The ledger drops under the headline only when the two no longer fit on one line — a wrapping
flex row with a 16rem headline floor, no breakpoint. Counts are Integers and labels present;
passing `meta:` as well raises, since one count belongs in the headline (Available Sign-Ups,
2026-11-05).

```erb
<%= ui_drill_down_row scheduling_slots_position_path(position.id, year: @year), position.title,
                      meta: pluralize(@slot_counts[position.id], "slot"),
                      badges: (ui_badge("#{inactive} inactive", :warning, size: "base") if inactive.positive?) %>

<%# Split count as a ledger on the right %>
<%= ui_drill_down_row path, position.title,
                      figures: [[upcoming, "upcoming"], [position.slot_count - upcoming, "past"]] %>

<%# Blocked row, with the reason underneath %>
<%= ui_drill_down_row path, position.title, meta: pluralize(count, "shift"),
                      blocked: prevent_training_signup?(position.id) do %>
  <div class="text-error">The Online Course must be completed first.</div>
<% end %>
```

**`blocked: true` renders a `<div>`, not a link.** It carries `aria-disabled="true"`, is muted
and shows a not-allowed cursor, drops the hover affordance, and defaults its icon to `"ban"`.
Use the block to say why the row is unavailable — the state alone is not an explanation.

Do not reach for `disabled:` on the link instead: that attribute is inert on an `<a>`, leaving
the row clickable, keyboard-reachable, and visually unchanged. Blocking a row in the UI is an
affordance, not enforcement — the destination action must still refuse on its own.

### ui_label_value

**File:** `app/helpers/ui_components/ui_label_value_helper.rb`

```ruby
ui_label_value(label_width: nil, size: :base, layout: :default, **options, &block)
```

A label/value list: one `<dl>`, a row per `list.row "Label", value` (or a block for the value). Its styles are
`components/label-value.css`.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `label_width:` | String | `nil` | Width of the label column in the default layout, in `rem` (`"9rem"`). Omit it and the column sizes to its content |
| `size:` | Symbol | `:base` | `:base` or `:sm` |
| `layout:` | Symbol | `:default` | How the rows are laid out, below. Anything else raises |
| `class:` | String | `nil` | Layout only: margin, a width, a `basis-*` |

| Layout | Rows | Use it for |
|--------|------|------------|
| `:default` | Label above its value below `lg`, beside it from `lg` up | Most lists |
| `:fitted` | Side by side at every width; the label column is as wide as its longest label (half the list at most), each label on its value's baseline | A few short labels in a narrow column |

```erb
<%= ui_label_value layout: :fitted do |list| %>
  <% list.row "Approval", ui_badge("approved", :success) %>
  <% list.row "Phone" do %>
    <%= link_to phone_format(person.home_phone), "tel:#{person.home_phone}", class: "tap-target-link" %>
  <% end %>
<% end %>
```

`:fitted` suits short labels: the label column stops at half the list's width, and a longer label wraps inside
it. `label_width:` belongs to the default layout and raises with any other.

**In use:** Person › Overview (`app/views/person/_summary_strip.html.erb`), `:fitted` for its four lists.

### ui_progress_bar

**File:** `app/helpers/ui_components/ui_progress_bar_helper.rb`

```ruby
ui_progress_bar(percentage, variant_or_options = {}, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `percentage` | Integer | required | Progress percentage (0-100) |
| `variant` | Symbol | `:primary` | Color variant (`:primary`, `:secondary`, `:success`, `:error`, `:warning`) |
| `size:` | Symbol | `:md` | Size variant (`:sm`, `:md`, `:lg`, `:xl`) |
| `label:` | String/Boolean | `nil` | Label text or `true` for percentage. It sits inside the fill and is clipped when the fill is narrower than the text, so print it only where it fits |
| `bar_class:` | String | `nil` | Additional classes for bar. `"progress-projected"` stripes the bar as an estimate, not yet earned |
| `aria:` | Hash | `{}` | ARIA attributes |

```erb
<%# Qualifications (common/qualifications/_track): time on duty, then the sign-ups estimate striped under it %>
<%= ui_progress_bar item.percentage, :primary, size: :lg, label: true, aria: { label: "#{name} on duty" } %>
<%= ui_progress_bar item.projected_percentage, :primary, size: :lg, bar_class: "progress-projected",
                    aria: { label: "#{name} with sign-ups, estimate" } %>
```

### credit_timeline_chart

**File:** `app/helpers/scheduling/position_credits_helper.rb`

```ruby
credit_timeline_chart(timeline)   # timeline: a Scheduling::CreditTimeline
```

One of the two approved charts (the other is `hq_forecast_gantt`, below): a
stacked step chart of a position's combined credit rate over time, with its
legend and day axis. `Scheduling::CreditTimeline`
(app/lib) turns the position's `PositionCredit` records into steps between
credit boundaries, ordering series longest-credit-first so a base rate sits at
the bottom and a daily bump rides on top. Plain HTML, no JavaScript: layout is
Tailwind utilities, and the only inline styles are custom properties carrying
the numbers the stylesheet cannot know (`--w` minutes, `--h` and `--y` credits
per hour against `--ymax`), the exception AGENTS.md > CSS Rules allows.

```erb
<%= credit_timeline_chart @timeline %>
```

**Accessibility:** hover readouts are daisyUI tooltips (`data-tip`), text never
wears a series colour, and the page pairs the chart with a Rate Table
`ui_section` listing every step (`credit_segment_makeup` spells a step the same
way in the table, the tooltip and the CSV export), so no value depends on
hovering. Only positive rates are drawn; a zero or negative credit still counts
in a step's total.

**Styling:** `app/assets/stylesheets/components/credit-chart.css` holds the
eight series colours (light and dark steps, validated for colour-vision safety
against the theme's surfaces) and the custom-property geometry; change colours
there and nowhere else. A ninth or later series shares one grey. A third chart
is a new component and needs approval per `design-rules`.

---

### hq_forecast_gantt

**File:** `app/helpers/scheduling/hq_forecast_helper.rb`

```ruby
hq_forecast_gantt(report, day)   # report: an HqForecastReport::Result, day: one of its days
```

A Gantt chart of one day of the HQ Check In/Out Forecast, midnight to
midnight. The top lane holds the check-in/out traffic, one bar per period, as
tall as its share of the day's busiest. A period with an HQ shift scheduled but
no lead, short, or window on duty is striped down its whole column, so a quiet
gap still shows; an hour with no HQ shift at any desk is closed and left plain.
Below it each HQ desk with a shift that day has a lane (a desk with nothing
scheduled gets none, so the pre-event desks appear only on their own days),
with every shift a bar over the hours it runs, labelled signed-up/maximum.
Shifts at one desk that overlap take a lane each. A shift running past
midnight is drawn on both days and squared off where the day cuts it. The
report's days are the calendar dates HQ is open on, and
`HqForecastReport::Result#shifts_on`, `#periods_on` and `#unstaffed_on` pick
what reaches into each; the day badge counts `#unstaffed_on`, so it agrees with
its chart. Plain HTML, no JavaScript. The only inline styles are custom
properties: `--start` and `--span` in minutes from midnight, and `--share` as a
percent of the busiest period.

```erb
<% @days.each do |day| %>
  <%= ui_section day.label, icon: "calendar-day", icon_type: :solid,
                 badge: hq_forecast_day_badge(@report, day), badge_color: :warning do %>
    <%= hq_forecast_gantt(@report, day) %>
  <% end %>
<% end %>
```

**Accessibility:** every mark says in words what it shows. Traffic bars are
`role="img"` with an `aria-label`. A shift with sign-ups is a link that opens
its sign-up dialog. Its name leads with the count the bar shows ("1/20 signed
up, HQ Window, 06:00 to 18:00"), so speech input can reach it by what is on
screen. Its hit area is the lane's full 40px tall and at least 36px wide: a
shorter bar's link reaches past it on both sides, lifted above its neighbours,
without moving the bar. A shift with no one signed up is `role="img"` and opens
nothing.

daisyUI tooltips repeat the words on hover, and on a shift they also show on
keyboard focus. The mark being read rises over the pinned lane names. A closed
tooltip is `display: none`, so it never stretches the chart or the page, and
every tooltip sits in an `aria-hidden` `.tooltip-content` rather than
`data-tip`, so a screen reader does not read it twice.

The legend keys all four marks, and the striping says what the colour does. A
count that does not fit inside its bar is hidden by a container query rather
than cropped. Below `lg` the chart keeps a 40rem minimum width and scrolls
sideways in its own box, with the lane names pinned and scroll padding that
keeps a focused bar clear of them; the top lane's tooltips open downward there.
In forced colours the marks keep a solid or dashed outline and the focused link
an outline. The chart prints with its colours.

**Styling:** `app/assets/stylesheets/components/hq-forecast.css` holds the two
grid columns, the three-hourly lines, the geometry, the tooltips, the hit areas
and the hatching. The colours are existing tokens: shift bars are
`bg-base-content/80` with `text-base-100`, traffic bars are
`bg-base-content/50`, a shift with no one signed up is `bg-warning` with a
dense hatch, and a gap in the top lane is thin stripes of the warning colour.

## Forms

Complete form documentation: [Form Helper API](form_helper.md)

### ui_form

**File:** `app/helpers/ui_components/ui_form_helper.rb`

```ruby
ui_form(model, url, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `model` | Object | required | ActiveRecord model |
| `url` | String | required | Form submission URL |
| `no_error_summary:` | Boolean | `false` | Skip automatic error summary |
| `layout:` | Symbol | `:vertical` | Default layout (`:vertical`, `:horizontal`, or `:auto`) |

### form_row

**File:** `app/helpers/form_helper.rb`

```ruby
form_row(options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `class:` | String | `nil` | Additional CSS classes |

### form_error_summary

**File:** `app/helpers/form_helper.rb`

```ruby
form_error_summary(model)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `model` | Object | required | ActiveRecord model with errors |

### Checkbox lists (`common/checkbox_row`, `common/checkbox_tile`, `common/checkbox_grid`, `common/checkbox_group`)

**Files:** `app/views/common/_checkbox_row.html.erb`, `app/views/common/_checkbox_tile.html.erb`,
`app/views/common/_checkbox_grid.html.erb`, `app/views/common/_checkbox_group.html.erb`

Four partials draw checkboxes that post into one array parameter. In each, the whole label is the 36px tap target.

| Partial | Is | Reach for it when |
|---------|----|-------------------|
| `common/checkbox_row` | One borderless row: the box and its label | The list is rows you lay out yourself (CSS columns, a grid), or each row needs its own content |
| `common/checkbox_tile` | A bordered box around one checkbox you supply | Each option stands alone as a tile |
| `common/checkbox_grid` | A ready-made grid of `checkbox_tile`s from `[[value, label], ...]` | The options are a plain list of values and labels |
| `common/checkbox_group` | A titled card (`ui_card`) holding several `checkbox_row`s | A long list is filed in groups |

`checkbox_row`, `checkbox_tile` and `checkbox_group` are rendered with `render layout:` (the block is the label,
the box, or the group's rows); `checkbox_grid` with a plain `render` and locals `name:`, `options:`, `selected:`,
`id_prefix:` and an optional `align:`. The locals of the row and the group:

| Local | Partial | Default | Description |
|-------|---------|---------|-------------|
| `name:` | row | required | The array parameter, trailing `[]` included |
| `value:`, `checked:`, `id:` | row | required | The box's value, its state and its unique id |
| `data:` | row | `nil` | Data attributes for the checkbox (a Stimulus picker's hooks) |
| `title:` | group | required | The card's heading, an `<h4>`. It names the group for a screen reader (`role="group"`) |
| `id:` | group | required | The heading's id, unique on the page |
| `body_class:` | group | `nil` | Lays the rows out: `"grid grid-cols-2"` for a card of short labels |

A long list filed in groups:

```erb
<%# Sent whatever the boxes say, so clearing them all arrives as a choice. %>
<%= hidden_field_tag "position[role_ids][]", "" %>
<div class="columns-2xs gap-x-4 *:break-inside-avoid *:pb-4">
  <% groups.each do |title, permissions| %>
    <div>
      <%= render layout: "common/checkbox_group", locals: { title:, id: "grant-group-#{permissions.first.id}" } do %>
        <% permissions.each do |permission| %>
          <%= render layout: "common/checkbox_row",
                     locals: { name: "position[role_ids][]", value: permission.id,
                               checked: granted.include?(permission.id), id: "grant-#{permission.id}" } do %>
            <%= permission.title %>
          <% end %>
        <% end %>
      <% end %>
    </div>
  <% end %>
</div>
```

The group cards flow in CSS columns, never a grid: `columns-2xs` gives as many 18rem columns as fit (one on a
phone, two on a tablet, three on a laptop) with no breakpoint. A column flow has no row gap, so each card sits in a
bare `<div>` that the flow pads underneath (`*:pb-4`) and keeps whole (`*:break-inside-avoid`); the card carries
no spacing of its own. **Padding, never a margin**: Safari carries a margin cut off by a column break over to
the top of the next column, which then starts 16px below its neighbour (seen on the iPad simulator; Chrome
drops the margin, so it looks right there). A group card is not a `<fieldset>` either: `components/forms.css`
gives every fieldset inside a form the rule and gradient of `f.fieldset`. A row inside a card may carry a short
label when the card's title says the rest ("Interface" under "Green Dot Training").

A form that replaces the whole list on save must draw every option, wherever it is filed: give the grouping a
last card for what nothing files. In use on the Position Records and Team Records forms
(`app/views/teams_positions/_role_grants.html.erb`, filed by `Role.grant_groups`).

## Autocomplete Field (`autocomplete_field`)

Renders a JSON-powered autocomplete search field with grouped results, filter chips, keyboard navigation, and metadata writeback.

### Form Builder Usage

```ruby
f.autocomplete_field :person_id,
  url: autocomplete_search_path,
  mode: "person_manage",
  label: "Search Person",
  limit: 10,
  meta_mapping: { "id" => "person_id", "status" => "person_status" },
  help_text: "Type to search by callsign or name"
```

### Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `url` | String | required | Autocomplete endpoint URL |
| `mode` | String | nil | Search mode identifier |
| `limit` | Integer | 5 | Max results |
| `min_length` | Integer | 2 | Min chars before search |
| `meta_mapping` | Hash | nil | Maps `item.meta` keys to hidden field IDs |
| `submit_on_select` | Boolean | false | Auto-submit form on selection |
| `recents_key` | String | nil | LocalStorage key for recent selections |
| `display_attribute` | Symbol | nil | Model attribute for display value |
| `label` | String | nil | Field label text |
| `help_text` | String | nil | Help text below field |
| `placeholder` | String | "Search…" | Input placeholder |

### Standalone Partial

```erb
<%= render "shared/autocomplete",
  url: autocomplete_search_path,
  mode: "person_manage",
  placeholder: "Search by callsign...",
  hidden_field_name: "person_id" %>
```

See `docs/autocomplete-component.md` for the complete API contract and behavior specification.

### A select with a callsign lookup (`callsign_lookup_controller`)

Owner-approved 2026-12-08, for a select whose usual choices are a short list but which must also take anyone
found by callsign. Render `shared/callsign_lookup` (`url:`, `input_id:`, `button_label:`, `aria_label:`, `limit:`)
inside an element with `data-controller="callsign-lookup"` and `data-callsign-lookup-group-value` beside a select
tagged `data-callsign-lookup-target="select"`. The secondary "Find by Callsign" button shows a
`shared/_autocomplete` with `form_field: true` and no name; `callsign_lookup_controller` adds the pick to the
select as an option (in the optgroup its `group` value names) and selects it. The select stays the only field
the form posts, so the server validates the id like any other choice. The suggestions endpoint includes
`CallsignSuggestions` (`callsign_query`, `render_callsign_suggestions`) over `Person.callsign_starting_with` and
answers the autocomplete JSON envelope with each item's `value` the id and its `label` the callsign.

In use on two pages:

- **Training › Mentoring › Mentor Assignment** (`app/views/training/mentoring/assignments/_roster.html.erb`):
  group `"Not a current mentor"` (`Training::MentoringHelper::NOT_A_CURRENT_MENTOR`), endpoint
  `training_mentoring_assignment_suggest_mentors_path` (`Training::Mentoring::AssignmentsController#suggest_mentors`,
  passing `except:` for the mentee), offers `ArtMentoring::Shifts.mentor_candidates` (`Person::ACTIVE_STATUSES`
  minus the mentee), limit `ArtMentoring::Shifts::MENTOR_LOOKUP_LIMIT` (8).
- **People › Leadership Ledger** (`app/views/people/leadership_ledger/_form.html.erb`):
  group `"Other Rangers"` (`People::LeadershipLedgerHelper::OTHER_RANGERS_GROUP`), endpoint
  `people_leadership_ledger_suggest_path` (`People::LeadershipLedgerController#suggest`), offers every account regardless of
  status because the ledger reaches back to 1992, limit `LeadershipLedger::LOOKUP_LIMIT` (8).

## Callsign Chips Field (`callsign_chips_field`)

Several callsigns in one input box, each a removable chip, over `shared/_autocomplete`. Owner-approved
2026-10-18 (messaging rework slice 3, mockup `a-compose`) for the messages compose form's recipients, and
(2026-10-18, by menu) capped at one chip for the HQ window's relay, whose one sender it names.

```erb
<%= f.callsign_chips_field :callsigns, url: suggest_callsigns_messages_path, label: "To", layout: :vertical,
                                       width: "w-full", help_text: "Everyone here sees every reply, in one shared conversation." %>
<%= f.callsign_chips_field :callsigns, url: suggest_callsigns_messages_path, label: "From", max: 1 %>
```

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `url` | String | required | Suggestions endpoint answering the autocomplete JSON envelope (`Autocomplete::ResponseBuilder`), each item's `value` the callsign |
| `max` | Integer | none | The most chips it holds; a new chip past it replaces the oldest (`data-callsign-chips-max-value`) |
| `placeholder` | String | "Add a callsign…", or "Choose a callsign…" with `max: 1` | The input's placeholder. It is not the name: the input has no `aria-label`, so the field's visible label names it |
| `label`, `help_text`, `layout`, `width`, `wrapper_class` | | | As every builder field (`build_field`): the label names the input, help and errors describe it |

- The attribute reads an array; each chip sends `<object>[<attribute>][]`. The chips are
  `shared/_callsign_chip` (`name:`, `callsign:`), `inline-flex min-h-9 rounded-full border border-line
  bg-base-200 text-sm`, each with a 36px `btn-ghost btn-square btn-circle` remove button labelled
  "Remove ‹callsign›". Existing tokens only.
- `callsign_chips_controller` makes a chip from a suggestion taken (`autocomplete.change`) or from the text
  typed when Enter finds no suggestion to take, never twice for one callsign (no case), and never sends the
  form on Enter. Removing a chip returns the focus to the input, and a press anywhere in the box but a
  button, a link or the suggestions puts the caret in the text (`#focus` on `mousedown`, which keeps the
  focus, so an open list stays). The server checks every callsign on send.
- The chips sit in `#<field id>_chips`, which a server choice is appended to: the messages page's Find
  Recipient modal (`MessagesConcern#select_callsign`) streams `shared/_callsign_chip` there, or replaces
  the list's one chip (`update`) on the relay, where the controller's cap does not run.
- A suggestion for someone who last signed in over two years ago carries two muted lines saying so
  (`MessagesConcern::AWAY_TOO_LONG`), the warning the relay's old one-person lookup gave.
- `shared/_autocomplete` gained `field_id:` (the text input's id, so the builder's label names it),
  `describedby:`, `wrapper_class:` (its box as a flex item) and `form_field:` (a form field with no hidden
  target: a selection only dispatches `autocomplete.change`) for this.
- The mailbox search field (`common/messages/_search_field`, 2026-10-30) holds its people as these chips
  too, under its own controller: `shared/_callsign_chip` takes `controller:` (default `callsign-chips`),
  the Stimulus identifier its target and remove action name, and the field passes `message-search`.
  `message_search_controller` extends `callsign_chips_controller` (the chips, their template, the
  case-blind dedupe, the max that drops the oldest, `chipValue`), less the rule that typed text becomes a
  chip: its text is a search. It runs the search as a chip comes or goes; the field sits outside the
  list's frame, so a search that fails (`turbo:submit-end`), and a page Turbo kept for Back mid-search,
  set the field back to the address: its text, and its people as chips.
  `shared/_autocomplete` gained `type:`, `value:` and `maxlength:` for its input, and `free_text:` (see
  `docs/autocomplete-component.md`) for it.
- Both fields pass `shared/_autocomplete` `positioned: false` and make their box `relative`, so the
  suggestions hang from the box, across all of it, rather than from the text beside the chips, where a
  chip left them a sliver of the width (`.ac-results` gets `left-0`).

---

## Interactive Components

### ui_accordion

**File:** `app/helpers/ui_components/ui_accordion_helper.rb`

```ruby
ui_accordion(summary_content, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `summary_content` | String / SafeBuffer | required | Summary label or HTML content |
| `open:` | Boolean | `false` | Render the accordion expanded |
| `unstyled:` | Boolean | `false` | Skip the default compact collapse classes |
| `summary_class:` | String | `nil` | Additional classes for the `<summary>` element |
| `content_class:` | String | `nil` | Additional classes for the content wrapper |
| `summary_html:` | Hash | `{}` | Extra HTML attributes for `<summary>` |
| `content_html:` | Hash | `{}` | Extra HTML attributes for the content wrapper |
| `class:` | String | `nil` | Additional classes for `<details>` |
| `id:` / `data:` / `aria:` | various | `nil` | Standard HTML attributes for `<details>` |

**Usage:**

```erb
<%= ui_accordion("Positions (3 positions)") do %>
  <div class="grid grid-cols-2 gap-1 text-sm text-body">
    ...
  </div>
<% end %>

<%# unstyled: fully custom shells only (e.g. the VC stage cards with their own CSS component) %>
<%= ui_accordion summary, unstyled: true, class: "box vc-stage",
                 summary_class: "vc-stage-summary", content_class: "vc-stage-body" do %>
  ...
<% end %>
```

For a plain disclosure (no collapse styling), use `ui_disclosure` instead.

### ui_disclosure

**File:** `app/helpers/ui_components/ui_disclosure_helper.rb`

```ruby
ui_disclosure(summary_content, options = {}, &block)
```

Native `<details>` / `<summary>` disclosure. Use `ui_accordion` for the DaisyUI collapse-arrow accordion styling;
use `ui_disclosure` for everything else: a bare inline expander (default) or a boxed card with a rotating chevron
(`variant: :card`).

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `summary_content` | String / SafeBuffer | required | Summary label or HTML content |
| `variant:` | Symbol | `:inline` | `:inline` (bare, 36px touch floor built in, keeps the native marker — never add `flex`) or `:card` (boxed, chevron) |
| `subtitle:` | String | `nil` | Card only: secondary line under the title |
| `open:` | Boolean | `false` | Render expanded |
| `summary_class:` | String | `nil` | Additional classes for the `<summary>` element |
| `content_class:` | String | `nil` | Additional classes for the content wrapper |
| `summary_html:` | Hash | `{}` | Extra HTML attributes for `<summary>` |
| `content_html:` | Hash | `{}` | Extra HTML attributes for the content wrapper |
| `class:` | String | `nil` | Additional classes for `<details>` (inline) or the card wrapper (card) |
| `id:` / `data:` / `aria:` | various | `nil` | Standard HTML attributes for `<details>` |

Card titles passed as plain strings render bold; SafeBuffer summaries control their own weight.

The card's wrapper carries `disclosure-card`. It is a hook, not a style: `components/disclosure.css` uses it to
leave a closed card that holds an `instruction-list` (such as a Line Formats reference) off a printed page. A card the
reader opened prints open, and a closed card holding anything else still prints its summary. Page explanations
("About This Report", "How This Page Works") use `ui_about` instead, and neither their button nor their slide-out
prints.

A form field inside a closed disclosure is still sent with its form. When a folded field must not be sent (a
choice the reader can no longer see), add `data: { controller: "disclosure-fields", action:
"toggle->disclosure-fields#sync" }`: `disclosure_fields_controller` disables every field inside while the
disclosure is closed, keeping its value. The compose form's Cadre or Delegation select uses it.

**Usage:**

```erb
<%# Inline: small "show more" expanders (keep text-base and Title Case per design-foundations / design-content) %>
<%= ui_disclosure "Rejection Message", summary_class: "text-stone-muted" do %>
  <%= simple_format rejection["message"] %>
<% end %>

<%# Card: boxed disclosure with title, optional subtitle, and rotating chevron %>
<%= ui_disclosure "Event Categories", variant: :card,
                  subtitle: "Show event filter options",
                  open: @form.event_filters.any? do %>
  ...
<% end %>
```

### ui_match_stepper

**File:** `app/helpers/ui_components/ui_match_stepper_helper.rb`

```ruby
ui_match_stepper(controller, label:, current:, total:)
```

| Parameter | Type | Description |
|-----------|------|-------------|
| `controller` | String | The Stimulus identifier the count target and the two buttons' actions name |
| `label:` | String | The group's accessible name ("Matches in this conversation") |
| `current:` | Integer | The match the page opens on, counted from 1 |
| `total:` | Integer | How many there are |

"Match 2 of 3" in a `join` between a Previous and a Next icon button (`chevron-up`,
`chevron-down`, `btn-square`). The count is a `span` styled as the join's first item, a polite
`role="status"` and the controller's `count` target; the buttons are `button_action`s named
"Previous match" and "Next match", acting on `controller#previous` and `controller#next`. The
controller rewrites the count as it steps. The rules (one stop per record, round past either end,
pinned on its own row): `docs/DESIGN-GUIDE.md` › Match Stepper. In use on the mailbox's pane, with
`search-matches` (below).

### ui_data_block

**File:** `app/helpers/ui_components/ui_data_block_helper.rb`

```ruby
ui_data_block(content, max_height: nil)
```

A scrollable, monospaced block for machine output: pretty-printed JSON, a request payload, an exception backtrace.
Used by the admin log pages, each of which had its own copy before.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `content` | String | required | The text to show. Escaped, never interpreted |
| `max_height:` | String | `nil` | A whole max-height class — `max-h-56`, `max-h-80`. Omit it and the block grows to its content |

```ruby
ui_data_block(error_log_pretty_data(row), max_height: "max-h-80")
```

How much of a payload is worth showing before it scrolls is a per-page judgement, which is why the height is the
caller's and not baked in.

### ui_icon_item

**File:** `app/helpers/ui_components/ui_icon_item_helper.rb`

```ruby
ui_icon_item(icon, icon_type = :solid, tone: nil, &block)
```

One line of an icon list: a FontAwesome icon and whatever the block says beside it. A helper rather than a partial
because the content is free-form — these lines hold sentences, `<strong>` runs, links and conditionals, not a label
local. The caller owns the surrounding `<ul>`.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `icon` | String / Symbol | required | FontAwesome icon name |
| `icon_type` | Symbol | `:solid` | `:solid` or `:regular` |
| `tone:` | String | `nil` | A whole icon colour class — `icon-success`, `icon-error`, `text-stone-subtle`. Omit it and the icon takes the surrounding ink |
| `&block` | Block | required | The line's content, wrapped in a `<span>` |

```erb
<ul class="space-y-2">
  <%= ui_icon_item "circle-check", :solid, tone: "icon-success" do %>
    Can be transferred to anyone
  <% end %>
  <%= ui_icon_item "circle-xmark", :solid, tone: "icon-error" do %>
    Cannot be sold
  <% end %>
</ul>
```

Renders `<li class="flex items-start gap-2">` with the icon at `mt-0.5 shrink-0`: `items-start` puts the icon on the
first line of a label that wraps, and the 2px nudge sits it on that line's optical centre.

### modal

**File:** `app/helpers/modal_helper.rb`

```ruby
modal(options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `id:` | String | auto-generated | Modal ID |
| `close_button:` | Boolean | `true` | Include close button |
| `placement:` | String | `"center"` | `"top"`, `"bottom"`, `"center"`, or `"end"`: a full-height slide-out from the right whose title bar stays pinned, for a list too long for a centred dialog |
| `on_demand:` | Boolean | `false` | A dialog that is part of the page: closed until a button calls `dialog#open`, and can be opened again. Its wrapper carries `data-controller="dialog"`. Without it the dialog opens as it is drawn and leaves the page as it closes |
| `class:` | String | `nil` | Additional CSS classes |

**Builder Methods:**

```ruby
modal(id: "my-modal") do |m|
  m.title "Modal Title"
  m.body { "Content" }
  m.footer do
    button_row do
      button_action "Confirm", :primary, data: { action: "controller#action" }
      modal_close_button "Cancel"
    end
  end
end
```

**Modal Builder Methods:**
- `title(header = nil, options = {}, &block)` - Modal title with close button
- `body(options = {}, &block)` - Modal body content
- `footer(options = {}, &block)` - Modal footer (wrapped in button_row)

### modal_dialog

**File:** `app/helpers/modal_helper.rb`

The scaffold every Turbo form dialog shares: the `turbo_frame_tag "modal"`
wrapper, a modal without the auto-appended close footer (the form supplies its
own), and the title. The block renders the body.

```ruby
modal_dialog(title:, id: nil, frame: "modal", **options, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title:` | String | required | Modal title (any expression) |
| `id:` | String | auto-generated | Modal ID |
| `frame:` | String/false | `"modal"` | Turbo frame to wrap in; pass `false` for partials streamed into an existing frame |
| `**options` | Hash | — | Passed to `modal` (`size:`, `placement:`, ...) |

```erb
<%= modal_dialog id: "assign-dialog", title: "Assign Application" do %>
  <%= form_with url: ..., builder: AppFormBuilder, data: { turbo_frame: "_top" } do |f| %>
    <%= f.select ... %>
    <%= modal_form_footer submit: "Save Assignment" %>
  <% end %>
<% end %>
```

### modal_form_footer

**File:** `app/helpers/modal_helper.rb`

The standard dialog-form footer: a submit plus a Cancel that closes the
dialog. Footers with more than one submit keep an explicit `button_row`.

```ruby
modal_form_footer(form = nil, submit:, close: "Cancel", **submit_options)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `form` | FormBuilder | `nil` | Pass `f` to submit through the builder; omitted, a bare `submit_button` is used |
| `submit:` | String | required | Submit label |
| `close:` | String | `"Cancel"` | Close-button label |
| `**submit_options` | Hash | — | Passed to the submit (`variant:`, ...) |

### confirm_modal

**File:** `app/helpers/modal_helper.rb`

```ruby
confirm_modal(options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title:` | String | `"Confirm"` | Modal title |
| `message:` | String | `"Continue?"` | Confirmation message |
| `confirm_label:` | String | `"Confirm"` | Confirm button label |
| `cancel_label:` | String | `"Cancel"` | Cancel button label |
| `variant:` | Symbol | `:primary` | Confirm button variant; `:error` for a destructive action |
| `method:` | String | `"get"` | HTTP method |

### modal_close_button

**File:** `app/helpers/modal_helper.rb`

```ruby
modal_close_button(label = "Close")
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `label` | String | `"Close"` | Button label |

### ui_slide_out / ui_about

**File:** `app/helpers/ui_components/ui_slide_out_helper.rb`

A trigger button paired with an on-demand slide-out dialog (`modal(placement: "end", on_demand: true)`),
wrapped in a `data-controller="dialog"` container.

```ruby
ui_slide_out(id, title, label, variant, icon: nil, wrapper_class: nil, **options, &block)
ui_about(label, **options, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `id` | String | required | DOM id for the `<dialog>` and the trigger's `aria-controls` |
| `title` | String | required | Slide-out header title |
| `label` | String | required | Button label (and the slide-out title for `ui_about`) |
| `variant` | Symbol | required | `ButtonHelper` variant for the trigger button |
| `icon:` | String | `nil` | FontAwesome `:solid` icon name on the trigger button |
| `wrapper_class:` | String | `nil` | CSS classes on the outer wrapper `<div>` |
| `**options` | Hash | — | Passed to `button_action` (on `ui_about`, `class:` replaces the wrapper's `my-4` instead; `class: nil` drops it) |

`ui_about` is the house helper for a page's one explanation ("About This Report" on a report or log,
"How This Page Works" on a page the reader operates). It fixes `id` to `"page-about"`, `variant` to
`:ghost`, `icon:` to `"circle-info"`, and wraps the pair in `print:hidden` (neither the button nor
the slide-out prints) and `my-4`. Pass `class:` to replace `my-4` or `class: nil` to drop it inside
a bar or side column (Shift Lead's report bar, photo crop).

**Usage:**

```erb
<%# Page explanation %>
<%= ui_about "About This Report" do %>
  <dl class="instruction-list">
    <dt>Where are the handheld radios?</dt>
    <dd>Handheld radios are left out by default; choose Radio in the filters to include them.</dd>
  </dl>
<% end %>

<%# Inside a toolbar or side column (drop the standalone my-4 margin) %>
<%= ui_about "About This Report", class: nil do %>
  <dl class="instruction-list">…</dl>
<% end %>

<%# General on-demand slide-out (e.g. Shift Lead's Below Minimum list) %>
<%= ui_slide_out "shift-lead-below-min", "#{pluralize(size, "Position")} Below Minimum",
                 "#{size} Below Minimum", :secondary, icon: "triangle-exclamation" do %>
  …
<% end %>
```

### button_row

**File:** `app/helpers/button_helper.rb`

```ruby
button_row(options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `sticky:` | Boolean | `false` | Opt-in only: stick to bottom on mobile (`< 1024px`) |
| `class:` | String | `nil` | Additional CSS classes |

`button_row` renders nothing when its block comes back blank, so a row whose every
button is conditional disappears instead of leaving an empty flex container. The
surrounding spacing is the caller's (`<div class="my-4">`), not the row's — `.button-row`
sets only `display`, `flex-wrap` and its gaps — so a wrapper that would otherwise be left
holding nothing still needs the same guard.

A `sticky: true` row is fixed to the bottom edge below `lg`, and the helper emits a
`.button-row-spacer` in front of it to hold its place in the flow. The helper counts the
controls it rendered and `components/buttons.css` turns the count into the row's own height,
so a conditional Delete button sizes its own spacer. See DESIGN-GUIDE, "Sticky Save Button
(Mobile)".

On a page with a `filter_bar`, the CSV export does **not** belong in a `button_row` — it
goes in the bar's `actions:`, built with `export_csv_link`.

### export_csv_link

**File:** `app/helpers/button_helper.rb`

```ruby
export_csv_link(url, label = nil, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `url` | String | required | The CSV endpoint, or a `data:` URI for a client-side download |
| `label` | String | `"Export CSV"` | A whole-report export says so: `"Export All to CSV"` |
| `variant:` | Symbol | `:secondary` | Only where an export is the page's primary action |
| `options` | Hash | `{}` | Passed to `button_link` — `download:`, `data:`, `class:` |

**Every CSV export in the app goes through this helper.** It carries the
`file-csv` icon, the secondary variant, and the 36px touch floor, so no call
site spells them and none can drift. On a page with a `filter_bar`, the result
belongs in the bar's `actions:`.

```erb
<%= export_csv_link(records_path(format: :csv)) %>
<%= export_csv_link(records_path(year: @year, format: :csv), "Export All to CSV") %>
```

### button_link

**File:** `app/helpers/button_helper.rb`

```ruby
button_link(label, variant, url, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `label` | String | required | Button label (or use block) |
| `variant` | Symbol | required | Button variant (`:primary`, `:secondary`, `:tertiary`, `:success`, `:error`, `:warning`, `:dark`, `:ghost`) |
| `url` | String | required | Link URL |
| `icon:` | String | `nil` | FontAwesome icon name |
| `icon_type:` | Symbol | `:regular` | Icon style |
| `size:` | String | `"sm"` | Size (`"xs"`, `"sm"`, `"base"`, `"lg"`, `"xl"`) |
| `disabled:` | Boolean | `false` | Disable button |
| `class:` | String | `nil` | Additional CSS classes |
| `method:` | Symbol | `nil` | HTTP method, submitted by Turbo (`data-turbo-method`) |
| `params:` | Hash | `nil` | Query params added to the URL; with `method:` Turbo submits them as the form fields |

### button_action

**File:** `app/helpers/button_helper.rb`

```ruby
button_action(label, variant, controller: nil, **options)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `label` | String | required | Button label |
| `variant` | Symbol | required | Button variant |
| `controller:` | String | `nil` | Stimulus controller on the button itself. Never one that wraps it: that starts a second copy owning none of the wrapper's targets. Acting on a wrapper takes only `data: { action: … }` |
| `icon:` | String | `nil` | FontAwesome icon name |
| `icon_type:` | Symbol | `:regular` | Icon style |
| `size:` | String | `"sm"` | Button size |
| `disabled:` | Boolean | `false` | Disable button |
| `class:` | String | `nil` | Additional CSS classes |

### submit_button

**File:** `app/helpers/button_helper.rb`

```ruby
submit_button(label = nil, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `label` | String | `"Save"` | Button label (always pass an entity-specific label like `"Save Profile"` per `design-content`) |
| `variant:` | Symbol | `:primary` | Button variant |
| `disabled:` | Boolean | `false` | Disable button |
| `size:` | String | `"sm"` | Button size |

### cancel_button / cancel_link

**File:** `app/helpers/button_helper.rb`

```ruby
cancel_button(url, label = nil, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `url` | String | required | Cancel destination URL |
| `label` | String | `"Cancel"` | Button label |
| `size:` | String | `"sm"` | Button size |

### edit_link

**File:** `app/helpers/button_helper.rb`

```ruby
edit_link(url, label = nil, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `url` | String | required | Edit URL |
| `label` | String | `"Edit"` | Button label (secondary style) |
| `size:` | String | `"sm"` | Button size |
| `icon:` | String | `"pen-to-square"` | Overrides the built-in icon; every edit control carries it by default |

### delete_button

**File:** `app/helpers/button_helper.rb`

```ruby
delete_button(url, label = nil, options = {})
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `url` | String | required | Delete URL |
| `label` | String | `"Delete"` | Button label |
| `size:` | String | `"sm"` | Button size |
| `confirm_message:` | String | `nil` | Message for the standard confirm dialog |
| `confirm_modal:` | Hash | `nil` | `confirm_modal` options for a custom dialog |
| `confirm:` | Boolean | `true` | `false` skips the dialog, only where a confirmation is already given another way |

It confirms by default: with neither message given, the standard dialog asks "Delete <thing>?" and says
whether it can be undone. Either dialog's Confirm button is `:error` (red) unless `confirm_modal:` passes its
own `variant:`.

### clipboard_button

**File:** `app/helpers/ui_components/clipboard_helper.rb`

```ruby
clipboard_button(text, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `text` | String | required | What a press copies |
| `label:` | String | `"Copy to clipboard"` | The copy icon's accessible name. Pass one wherever a page shows more than one copy control |
| `use_flex:` | Boolean | `false` | For a block of several lines: the icon sits beside the block, centred on its height |

Renders the block, then a copy icon. The block is what is shown; `text` is what is copied.

```erb
<%= clipboard_button person.email, label: "Copy email address" do %>
  <%= mail_to person.email %>
<% end %>
```

A copy is confirmed by a "Copied" tip on the control, put there by the `copy-to-clipboard` controller
(`app/javascript/controllers/copy_to_clipboard_controller.js`). Behaviour, placement, and styling:
`docs/DESIGN-GUIDE.md` > Copy Confirmation.

A full button that copies takes the same controller and is confirmed the same way. It needs an icon:
the controller animates it.

```erb
<%= button_action "Copy Email List", :secondary, controller: "copy-to-clipboard",
                  icon: "copy", icon_type: :regular,
                  data: { action: "copy-to-clipboard#copy",
                          copy_to_clipboard_content_value: emails.join(", "),
                          copy_to_clipboard_success_class: "btn-copy-success" } %>
```

Covered by `test/system/copy_to_clipboard_test.rb`.

### sidebar_menu

**File:** `app/helpers/sidebar_helper.rb`

```ruby
sidebar_menu(theme = "me", id: "sidebar-drawer", width: "w-65 lg:w-50", &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `theme` | String | `"me"` | Theme (`"me"`, `"admin"`, `"hq"`) |
| `id:` | String | `"sidebar-drawer"` | Drawer ID |
| `width:` | String | `"w-65 lg:w-50"` | Drawer width classes |

Every layout fills it with `sidebar_render_menu(Menus::…, @menu_context)`, which builds the three helpers below
from the menu definition; no view calls them directly.

### sidebar_section

**File:** `app/helpers/sidebar_helper.rb`

```ruby
sidebar_section(title, theme: "me", &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | required | Section title |
| `theme:` | String | `"me"` | Theme name |

### sidebar_submenu

**File:** `app/helpers/sidebar_helper.rb`

```ruby
sidebar_submenu(title, theme: "me")
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | required | Submenu title |
| `theme:` | String | `"me"` | Theme name |

### sidebar_item

**File:** `app/helpers/sidebar_helper.rb`

```ruby
sidebar_item(title, url, active: nil, active_prefix: false, theme: "me", root: false, **html_options)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | required | Item title |
| `url` | String | required | Link URL |
| `active:` | Boolean | auto-detect | Manually set active state |
| `active_prefix:` | Boolean | `false` | Keep the item active for descendant routes with the same path prefix |
| `theme:` | String | `"me"` | Theme name |
| `root:` | Boolean | `false` | Root path for active detection |

---

### ui_task_rail_link & task_state_icon

**File:** `app/helpers/ui_components/task_rail_helper.rb`

Shared row link and state icons for a Task Rail (used by HQ › Shift Check In/Out and Me › Tickets & Stuff). Reuses `.review-line` for the selected row highlight.

```ruby
ui_task_rail_link(task, url, current:, state: task.state, **options)
task_state_icon(state)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `task` | Object | required | Responds to `title`, `status`, and `state` |
| `url` | String | required | Destination URL (navigated with `data-turbo-action="replace"`) |
| `current:` | Boolean | required | Marks the active row with `aria-current="true"` |
| `state:` | Symbol | `task.state` | Icon state override (`:done`, `:next`, `:needed`, `:open`, `:none`, `:later`) |

---

### ui_choice_card

**File:** `app/helpers/ui_components/choice_card_helper.rb`
**Styles:** `app/assets/stylesheets/components/choice-card.css`

A radio-style choice rendered as a full-width card button (`button_to`) that submits in place via Turbo `replace`. Cards sit inside a `role="group"` labelled by the step's question.

```ruby
ui_choice_card(title, url, params: {}, price: nil, selected: false, id:, confirm: nil) { ... }
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `title` | String | required | Card heading (`heading-title`) |
| `url` | String | required | Submission URL |
| `params:` | Hash | `{}` | Hidden form parameters submitted with the button |
| `price:` | String | `nil` | Optional price label aligned at the end of the title row |
| `selected:` | Boolean | `false` | Marks the card with `choice-card-on`, `aria-pressed="true"`, and a solid primary check |
| `id:` | String | required | Stable DOM id so Stimulus can restore focus after a morph |
| `confirm:` | String | `nil` | Optional `data-turbo-confirm` message |

---

## Notifications

### ui_callout_box

**File:** `app/helpers/ui_components/notice_box_helper.rb`

```ruby
ui_callout_box(type, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `type` | Symbol | required | Box type (`:success`, `:info`, `:warning`, `:error`, `:secondary`) |
| `accent:` | Boolean | `false` | Use accent style (left border) |
| `title:` | String | `nil` | Box title |
| `box_header:` | Boolean | `false` | Use as header style |
| `icon:` | String/Boolean | auto | FontAwesome icon name or `false` to hide |
| `icon_type:` | Symbol | `:solid` | Icon style |
| `class:` | String | `nil` | Additional CSS classes |

### ui_alert_banner

**File:** `app/helpers/ui_components/notice_box_helper.rb`

```ruby
ui_alert_banner(label, type, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `label` | String | required | Banner label/title |
| `type` | Symbol | required | Banner type (`:success`, `:info`, `:warning`, `:error`) |
| `class:` | String | `nil` | Additional CSS classes |

### ui_empty_state

**File:** `app/helpers/ui_components/notice_box_helper.rb`

```ruby
ui_empty_state(message = nil, options = {}, &block)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `message` | String | `nil` | Message text (or use block) |
| `icon:` | String | `nil` | FontAwesome icon name |
| `icon_type:` | Symbol | `:regular` | Icon style. Regular draws only the icons in `lib/fontawesome/regular-icons.txt`: pass `:solid` for any other (`fa_icon` raises in development and test) |
| `class:` | String | `nil` | Additional CSS classes |

### ui_toast_render

**File:** `app/helpers/ui_components/toast_helper.rb`

```ruby
ui_toast_render(toast_message, toast_type, for_streaming = false)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `toast_message` | String | required | Toast message text |
| `toast_type` | Symbol | required | Toast type (`:success`, `:info`, `:warning`, `:notice`, `:error`). Error and alert toasts stay until closed; the rest close after six seconds. See `docs/DESIGN-GUIDE.md` > Flash Messages |
| `for_streaming` | Boolean | `false` | Render for Turbo Stream |

### ui_toast_stream

**File:** `app/helpers/ui_components/toast_helper.rb`

```ruby
ui_toast_stream(message, type)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `message` | String | required | Toast message text |
| `type` | Symbol | required | Toast type |

---

## Utilities

### callsign_link

**File:** `app/helpers/link_helper.rb`

```ruby
callsign_link(person, path = nil, **options)
```

Person link showing their callsign, styled with `LinkHelper::TABLE_LINK_CLASSES`
(deliberately under the touch floor for dense table rows). Defaults to the person
page; pass a path to point somewhere else. Use the constant directly for
non-callsign table links (`class: LinkHelper::TABLE_LINK_CLASSES`).

```erb
<%= callsign_link row.person %>
<%= callsign_link row.person, person_tickets_provisions_path(row.person) %>
```

### bulk_select

**File:** `app/helpers/ui_components/bulk_select_helper.rb`

Markup kit for the `checkbox-select-all` Stimulus controller.

```erb
<%= bulk_select do %>
  <%= bulk_select_all label: "Select every problem-free item" %>   <%# bar form + live count %>
  <%= bulk_select_all aria_label: "Select all slots" %>            <%# compact heading-cell form %>
  ...
  <%= bulk_select_checkbox "ids[]", row.id, checked: false,
                           id: "row-#{row.id}", aria_label: "Select #{row.name}",
                           skip_select_all: !row.selectable? %>
  <%= bulk_select_count %>  <%# optional extra "N selected" text %>
<% end %>
```

Submit buttons opt in with `data: { checkbox_select_all_target: "submit" }`.

A checkbox outside its form names it with `form:`, and `label_class:` adds to the label
around the box, which is its tap target: the mailbox stretches it over the whole row
(`after:absolute after:inset-0` in a `relative` row).

The count renders "0 selected" on the server, so the controller has nothing to
write into its live region on load. A page whose rows start ticked passes how
many to whichever renders the count: `bulk_select_all label: ..., selected: rows.count(&:ready?)`
or `bulk_select_count selected: n`. A count left wrong still corrects itself on
load, but is then announced out of context.

### fa_icon

**File:** `app/helpers/icon_helper.rb`

```ruby
fa_icon(name, style = nil, html_options = {}, text = nil)
```

`style` is positional, and the options come after it: `fa_icon "ban", :solid, end: 2`,
never `fa_icon "ban", end: 2`. Written first, the options land in `style`, the icon gets no
style class, and it draws nothing.

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `name` | String/Symbol | required | A Font Awesome Free 7.1 icon name (`_` reads as `-`) |
| `style` | Symbol/String | `"regular"` | Icon style (`"regular"`, `"solid"`, `"brands"`) — Free styles only. `nil` means regular |
| `html_options` | Hash | `{}` | The options below, plus any HTML attribute |
| `text` | String | `nil` | Text to append after icon |

| Option (in `html_options`) | Type | Default | Description |
|-----------|------|---------|-------------|
| `start:` | Integer | `nil` | Start margin spacing, `1` or `2` (`ms-1`, `ms-2`). Never inside a button: the `.btn` gap already spaces it |
| `end:` | Integer | `nil` | End margin spacing, `1` or `2` (`me-1`, `me-2`). Same rule |
| `size:` | String | `nil` | Icon size (`"xs"`, `"sm"`, `"lg"`, `"2x"`, etc.) |
| `fixed:` | Boolean | `false` | Fixed width icon |
| `class:` | String | `nil` | Additional CSS classes |
| `label:` | String | `nil` | What the icon means, for an icon with no words beside it. Sets `title` and appends the label as a screen-reader-only sentence (every icon is `aria-hidden`) |

In development and test, `fa_icon` raises `ArgumentError` for a name that is not an icon in
Font Awesome Free 7.1 (or one the generated subset lacks: rerun `bin/rails fontawesome:subset`),
and for a style other than regular, solid or brands. Production runs no check. For a literal
name no test renders, `test/helpers/icon_helper_test.rb` scans `app/` and `config/` for the
names written as the first argument of `fa_icon` or `ui_icon_item`, as `icon:` and `empty_icon:`
values, as the `name:` of a `{ name:, style: }` map, and as `fa-` classes.

The regular style draws only the icons in `lib/fontawesome/regular-icons.txt`. Font Awesome
Free's regular font has no glyph for any other name, and the browser draws a crossed box in its
place, so pass `:solid` for an icon not on the list. In development and test `fa_icon` raises
`ArgumentError` for a regular icon that is not on it, whether the style is `nil`, `:regular` or
`"regular"`, and the same test file checks each `fa-regular fa-NAME` class written by hand. The
list is generated from the font, never edited: after a Font Awesome upgrade, rerun
`node bin/fontawesome_regular_icons.js`.

### nav_link_to

**File:** `app/helpers/link_helper.rb`

```ruby
nav_link_to(name, path, options = {}, is_root = false)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `name` | String | required | Link text |
| `path` | String | required | Link URL |
| `options` | Hash | `{}` | HTML options |
| `is_root` | Boolean | `false` | Exact match for root path |

### turbo_empty_frame

**File:** `app/helpers/turbo_helper.rb`

```ruby
turbo_empty_frame(target_id)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `target_id` | String | required | Turbo frame ID to empty |

### turbo_response

**File:** `app/helpers/turbo_helper.rb`

```ruby
turbo_response(streams)
```

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `streams` | Array | required | Array of Turbo Stream actions |

### Mentoring roster card (`common/mentoring/_walk_card`, `common/mentoring/_result_field`)

One mentee on a mentoring roster: a tinted band with who they are and the controls for how the shift ended, the
block as the body, and an optional foot under a dashed rule. Strict locals `(id:, heading:, meta:, band:, foot: nil,
foot_id: nil)`; `band` and `foot` are captured markup. `_result_field` is the band's Result select
`(fields:, statuses:, selected:, callsign:, html: {})`, its label beside it from `lg`.

```erb
<%= render layout: "common/mentoring/walk_card",
           locals: { id: "cub-#{person.id}", heading: person_display_link(person, person.id), meta:, band: } do %>
  <%# the card's body: the mentor select, the notes %>
<% end %>
```

**In use:** Training › Mentoring › Mentor Assignment (`training/mentoring/assignments/_roster`) and Mentoring ›
Cheetah Cubs (`mentoring/cheetah_cubs/_cub_card`). Render a roster's cards through it; do not copy its classes.

### scroll-to-top (Stimulus)

**File:** `app/javascript/controllers/scroll_to_top_controller.js`

```erb
<div data-controller="scroll-to-top" hidden></div>
```

Scrolls the page to its top when the element renders. Required at the top of every results page rendered at 422 from a POST — Turbo morphs a form-submission render into the page (the layout's `turbo_refreshes_with method: :morph`; a submission clears Turbo's current visit, so its render counts as a refresh), which keeps the page's scroller where it was, landing the reader at the old submit button instead of the summary. It scrolls that scroller, `div.drawer-content` or, without a sidebar, `<main>` (`scrollParent`, `controllers/scrolling.js`), since `body` is `h-dvh` and the window never scrolls; until 2026-10-30 it called `window.scrollTo` and did nothing (`test/system/scroll_to_top_test.rb`, on Bulk Lookup). Do **not** add it to form re-renders with validation errors; preserved scroll is correct there. Assert it in the controller test with `assert_select "[data-controller=scroll-to-top]"`.

### review-pane (Stimulus)

**File:** `app/javascript/controllers/review_pane_controller.js`

```erb
<div class="flex flex-col lg:flex-row gap-4" data-controller="review-pane">
  <div><%# the list: each line is a.review-line[data-turbo-frame=uf-pane][data-review-pane-target=line][data-review-id] %></div>
  <aside class="review-pane" data-review-pane-target="pane">
    <%= turbo_frame_tag "uf-pane", target: "_top", data: { turbo_action: "advance" } do %>
      <div data-review-id="<%= person.id %>">…</div>
    <% end %>
  </aside>
</div>
```

Selecting a line is not script: each line's link names the pane's frame, which advances the URL to
`?person=`, so the link fetches the pane alone and swaps only it. The list is never re-rendered, so
focus stays on the link the reader activated. The controller keeps the list in step with the pane:
on connect and on `turbo:before-frame-render` it reads what the pane shows (`data-review-id`, on the
pane's content and on each line: a person id on the review pages, a thread id in the mailbox), keeps
it, and moves the lines' `aria-current` to that one; a line rendered later (a streamed or lazily
loaded list) takes the kept id as it connects. It also decides where the pane sits: from `lg` up in
the workspace's second column, below it under the selected line, scrolling that line back into view
when the pane leaves from above it. It moves the pane on `turbo:load`, once Turbo has finished the
visit: moving a `<turbo-frame>` while it loads disconnects it and cancels its request. On connect (a
full load, a redirect back, a Back restore) it scrolls the selected line to the top, because the
layout scrolls an inner element whose position neither a load nor Turbo's snapshot keeps.

`data-review-pane-park-value="false"` is for a workspace whose pane is hidden below `lg` (the
mailbox, `common/messages/_workspace`). The pane then stays put. Its frame is rendered `disabled`
and the controller enables it from `lg` up only -- Turbo hands a link to a frame only while the frame
is enabled -- so below `lg`, and before the controller loads, a line's link is an ordinary page
visit. On connect it only brings an out-of-view line into view (`block: "nearest"`), since a header
sits above that list. A lazily loaded list (the thread page's) is placed on its first `turbo:frame-load`:
where the pane sits under the list (the HQ window's tablet layout) the pane comes back on screen, since
the list pushed it down as it loaded, and beside the list the open line comes into view. When the viewport crosses
`lg` it sets the pane and the `list` target's `hidden lg:block` to what a load of the current
address would render, so a record opened in the frame stays on screen once the viewport narrows.

The pane's CSS is `components/review-pane.css`: from `lg` up the `review-pane` class caps its height
at the viewport less the navbar and its offsets, so a long history scrolls inside the sticky pane;
`.review-line[aria-current=true]` marks the selected line and `.review-line-flagged` tints a raised
Personnel flag's line red unless it is selected. In use on VC › Unified Flagging, In-Person
Training › Unified Flagging, People › Unified Flagging and Mentoring › Post Season Summary,
Potential Alphas and Alpha Status
(`app/views/common/unified_flagging/_review_workspace.html.erb`), and on the three Messages
mailboxes (`app/views/common/messages/_workspace.html.erb`, frame `messages-pane`).

A link inside the pane that loads another record names the pane's frame the way a line does
(`data: { turbo_frame: "messages-pane" }`): the controller then marks that record's line on
`turbo:before-frame-render`, as for a click in the list, and below `lg` the disabled frame makes it a
page visit. The mailbox's Next Undelivered `button_link` (Person and HQ, `_messages_panel_header`) is one.
A link in the pane that should leave it names `_top` instead: the header sits in a frame of its own
(`messages-panel-header`), which would otherwise capture it. Inside the HQ shell, beside its 191px
summary column, the mailbox's list column is under 20rem from `lg` to about 1210px (245px at 1024,
308px at 1180, measured 2026-10-18), so there the pane drops under the list: `components/hq-window.css`
queries the workspace's own width (`.messages-workspace`, a container under 50rem) and sets the columns
stacked. The pane stays put (park=false) and its frame stays enabled, so a row still loads it. From
about 1230px (20.5rem) the split holds, 348px at 1280 and 412px at 1440.

**Server side** (`UnifiedFlaggingConcern`): `review_selection(summaries)` sets `@selected` and
`@history` from `?person=`, among the rows shown; `review_pane_request?` is true for a
`Turbo-Frame: uf-pane` request, which `render_review_pane(**extras)` answers with `_review_pane`
alone. A page with its own `#index` calls both before building its list.

**Partials** (`app/views/common/unified_flagging/`, strict locals): `_review_workspace` is a layout
(`pane:`; the block is the list's sections); `_review_list` (`rows:`, `year:`, `selected_id:`,
`extra:` — a partial path for a page's own word on each line); `_list_row` (`summary:`, `year:`,
`selected_id:`, `extra:`); `_review_pane` (`summary:`, `history:`, `year:`, `extra_chips:`,
`extra_meta:` — partial paths for a page's own chips and line, which Post Season keeps in
`Mentoring::PostSeasonSummaryHelper::PANE_EXTRAS`); `_name_line` (`person:`, `chips:`);
`_signal_line` (`summary:`, `lead:`); `_note_buttons` (`person:`, `year:`); `_history` (`person:`,
`history:`, `year:`, `note_buttons:`); `_group_tiles` (`counts:`, `active:`, `year:` — the stat
tiles, one per group of `UnifiedFlaggingConcern#unified_flagging_group_meta`, which a page
overrides to word its groups). The pattern and its rules: `design-layouts` › Pattern 7.

### message-select (Stimulus)

**File:** `app/javascript/controllers/message_select_controller.js`

Select mode on the mailbox's list column (`common/messages/_workspace`), on the same element as
`checkbox-select-all`, which keeps the count, "Select all" and the buttons. `start` puts
`data-selecting` on the column, makes the rows' links `inert` and moves focus to "Select all";
`stop` undoes it, drops the ticks and returns focus to Select. Markup shows and hides by the
attribute alone (`in-data-selecting:block`, `in-data-selecting:hidden`).

| Target | On |
|--------|----|
| `start` | The Select button; disabled while the column holds no list |
| `list` | The `<ul>` of rows; the mode ends when it is replaced (an action's answer, a search) |
| `line` | Each row's link |

The column also needs `turbo:before-morph-attribute->message-select#keep`, or a live reply's morph
of a row would drop its tick and make its link open again (a page refresh, which morphs the column
itself, ends the mode), and `keydown->message-select#ignoreEnter`, or Enter in a checkbox would
press the first button of the form it belongs to.

### thread-live (Stimulus)

**File:** `app/javascript/controllers/thread_live_controller.js`

```erb
<%= tag.div id: "messages-thread", role: "log", aria: { label: "Conversation", live: "polite" },
            data: { controller: "thread-live", thread_live_url_value: mark_read_message_path(message) } do %>
```

The open thread on Me › Messages (ruling D6 of the messaging rework). A reply lands in
`#messages-thread` live, appended by a turbo-stream broadcast (`PersonMessage#announce_to_recipient`,
`turbo_stream_from message_owner, message` in `_messages_panel`); when a card the server marked
`data-unread` -- someone else's, not yet read by the owner -- is added while
`document.visibilityState` is `visible`, the controller posts the URL (`MessagesConcern#mark_read`,
idempotent) as a turbo-stream request, and the answer updates the navbar envelope, the Unread tab's
count, the thread's row and the cards. A card added in a hidden tab stays New. It watches with a
MutationObserver, not Stimulus targets, because target callbacks also fire for the cards already on
the page when it connects. Only /me renders it: Person and HQ never mark a thread read by looking.

---

### form-rows (Stimulus)

**File:** `app/javascript/controllers/form_rows_controller.js`

```erb
<div data-controller="form-rows" data-form-rows-noun-value="column">
  <%= ui_table do |t| %>
    ...
    <%= t.row data: { form_rows_target: "row" } do %>
      <%= t.row_header 3, data: { form_rows_number: true } %>
      <%= text_field_tag "thing[row_names][]", name, id: "thing-2-name", aria: { label: "Name of row 3" },
                         data: { form_rows_label: "Name of row {n}", form_rows_id: "thing-{i}-name" } %>
      <div role="toolbar" aria-label="Row 3 actions" data-form-rows-label="Row {n} actions"
           data-action="keydown->form-rows#step">
        <%= button_action "", :secondary, class: "btn-square", icon: "arrow-up", icon_type: :solid,
                          tabindex: 0, data: { action: "form-rows#up" } %>
        <%# ... form-rows#down, form-rows#insert, form-rows#remove, each tabindex: -1 %>
      </div>
    <% end %>
  <% end %>
  <template data-form-rows-target="template"><%# one blank row, drawn by ui_table_rows %></template>
</div>
```

The rows of a form edited in the page: `up` and `down` move a row one place, `insert` puts a copy
of the template's blank row under it and focuses its first field, and `remove` deletes it. Nothing
is sent to the server: the form posts its rows in the order they stand, so the server reads the
order, and what is gone, from the lists it is sent. Every change fires an `input` event on the
controller's element.

- **A move** reorders the row elements, so everything in a row travels with it: what its fields
  hold, a hidden field and the label drawn beside it, the mark of a refused save. The focus is put
  back on the arrow that was pressed.
- **A delete** of a row that holds anything asks first, in the app's confirm dialog, naming the row
  by `data-form-rows-noun-value` ("row" when not given), its number and the first value a reader can see. A blank
  row goes without a question; a hidden field counts as holding something. The only row left is
  swapped for a copy of the template's blank row, so there is always one to insert under.
- **Any of the three** changes where rows stand, so every row is numbered again from the patterns its
  elements carry, `{n}` for the row's number and `{i}` for its index: `data-form-rows-number` (the
  text), `data-form-rows-label` (the `aria-label`) and `data-form-rows-id` (the `id`, which keeps
  ids unique and as the server would draw them, so a morphed 422 lines the rows up).
- **The arrows at the ends**: draw both on every row and put `invisible` on the first row's up and
  the last row's down; the controller moves that class as the ends change.
- **One tab stop a row**: the buttons sit in a `role="toolbar"`, `tabindex="0"` on the first that
  shows and `-1` on the rest; `step` walks them with the left and right arrow keys (Home and End
  go to the two ends), and the controller moves the stop when the first button changes. Both come from
  `app/javascript/controllers/toolbar.js` (`stepToolbar`, `setTabStop`), which any controller
  drawing such a group can import.

Three things the page around it has to do, because its unsaved state lives in the DOM:
`data: { controller: "unsaved-changes" }` on the form, so leaving asks first;
`html: { autocomplete: "off" }` on the form, so a browser does not put typed values back by id
after a reload (the ids are renumbered); and `turbo_exempts_page_from_cache`, so Back fetches the
page instead of showing the unsaved rows again.

Use it for rows that are fields of one form saved as a whole. A list with nothing unsaved beside
it keeps `common/_move_buttons`, a PATCH and a reload per click.

In use on `app/views/ticketing/trs_formats/_column_row.html.erb` (controls from
`Ticketing::TrsFormatsHelper`); exercised by `test/system/ticketing/trs_format_rows_test.rb`.

### source-picker (Stimulus)

**File:** `app/javascript/controllers/source_picker_controller.js`

```erb
<div data-controller="source-picker">
  <%= ui_form(@format, path) do |f| %>
    ...
    <%= trs_column_source index, source %>  <%# hidden key + a button naming it, per row %>
  <% end %>
  <%= render "source_picker" %>            <%# <template> holding the dialog, outside the form %>
</div>
```

Chooses a value for a hidden field from a dialog of buttons instead of typing it: what fills a
column of a TRS format. A press on a row's button (`source-picker#open`) copies the template's
dialog, titles it for that row, marks the current choice (`aria-pressed`, primary, and the
`autofocus` the dialog opens on) and greys every choice another row's hidden field already
holds (`aria-disabled`, with the row that holds it in its tooltip). A press on a choice
(`source-picker#choose`) writes its `data-source` to the hidden field and its `data-label` to the
button, fires an `input` event and closes; the dialog hands the focus back to the row's button
itself. A press on the current choice only closes, and a press on a greyed one changes nothing
and names the row that holds it in the `note` target, a `role="status"` line. The second press
of a double-click on a row's button is dropped, since it lands inside the dialog. Each
group of choices is a `role="toolbar"` with one tab stop (`controllers/toolbar`).

The dialog is built with `ModalHelper#modal`, which makes it single-use: its own controller shows
it on connect and removes it on close, and loads lazily. So the picker is a copy each time, shown
and removed by this controller, and any button in it that is not a choice closes it. Keep the
template outside the form: the modal's backdrop is a `<form method="dialog">`.

In use on `app/views/ticketing/trs_formats/edit.html.erb` (`_source_picker`, choices from
`Ticketing::TrsFormatsHelper#trs_source_groups`); exercised by
`test/system/ticketing/trs_format_rows_test.rb`.

### scroll-to-element (Stimulus)

**File:** `app/javascript/controllers/scroll_to_element_controller.js`

```erb
<div data-controller="scroll-to-element" data-scroll-to-element-id-value="group-7" hidden></div>
```

Brings one element into view when the page renders, named by its id, or by a selector in
`data-scroll-to-element-selector-value` for an element not fixed at render (the mailbox's ringed
card, which the stepper moves). Use it to put the reader back beside the record they just changed
after an edit redirects them to a list or a parent page. An element already in view is left where
it is: scrolling it to the top would only hide what sits above it. In view is on screen, a hit test
of its top and bottom edges, so an element clipped by a scroller, past the window's edge or under
the navbar is not; and at least its `scroll-margin-top` below the top of what scrolls it, the room
it keeps for something pinned there (the mailbox's stepper).

**An element inside a scroller of its own** names that scroller as a selector in
`data-scroll-to-element-container-value` (the mailbox's pane, `.review-pane`, which scrolls itself
from lg up). While the container scrolls, it moves first, putting the element at its top less the
element's `scroll-margin-top` -- measured past any CSS `zoom` on the way up (the HQ shell's), since
`getBoundingClientRect` reads drawn pixels and `scrollTop` the container's own. If the element is
still off screen, the page then brings the container on screen, only as far as it takes
(`block: "nearest"`): stacked under the list in the HQ window, or starting too low for its foot to
show. A container wholly on screen stays put, so an element taller than it never drags the page. `scrollIntoView` alone would move every container around the element, the page under
the pane too, carrying the list beside it away from the row the reader chose, and its
`container: "nearest"` option is Chrome's alone. With no container named, or one that is not
scrolling, the page scrolls the element to its top.

**A `#fragment` cannot do this job after a form submission.** Turbo takes the page to visit from the
response's URL, and a URL's fragment is not part of it, so `redirect_to path(anchor: "group-7")` from a
POST, PATCH, or DELETE is silently dropped and the reader lands at the top. (Fragments still work for
ordinary link visits.) Carry the id as a query parameter instead, and render this marker for it:

```ruby
# Controller: only a record actually on the page, so a stale link scrolls to
# nothing -- and to_s first, or `?group[]=1` arrives as an Array and raises.
@focus_group_id = @groups.map(&:id).find { |id| id == params[:group].to_s.to_i }
```

It scrolls smoothly, or at once for a reader who asked for less motion;
`data-scroll-to-element-behavior-value="auto"` jumps for everyone (System Settings). In use on Survey Management
(`app/views/communication/surveys/show.html.erb`), on System Settings
(`app/views/admin/settings/index.html.erb`), on VC › BPGUID Lookup, where a refused link's
notice streams into the slot above the results (`app/views/vc/bpguid/_link_refused.html.erb`), and
in the mailbox, where a search's hit opens its thread on the first message holding a match
(`app/views/common/messages/_thread.html.erb`).

The scrolling itself is `app/javascript/controllers/scrolling.js`, a module of functions, not a
controller: `reveal(target, container, {behavior})` (all of the above; `behavior: "auto"` moves at
once, as a stepper's steps must), `onScreen`, `scrollWithin(scroller,
target, {offset, behavior})` (a scroller moved until the target's top sits `offset` of its own
pixels inside it, through any CSS zoom), `scrollParent` (the nearest ancestor that scrolls, by
behaviour: overflow-y auto or scroll with more in it than shows) and `scrollBehavior()` (`"smooth"`,
or `"auto"` for a reader who asked for less motion). Every other controller that scrolls to
something imports from it; the one exception is the autocomplete, on every signed-in page, which
reads the media query itself rather than fetch this module for one line.

### search-matches (Stimulus)

**File:** `app/javascript/controllers/search_matches_controller.js`

```erb
<%= tag.div data: { review_id: message.id, controller: ("search-matches" if landing) } do %>
  …
  <div class="sticky top-2 z-10 w-fit ms-auto mb-3 bg-base-100 rounded-field">
    <%= ui_match_stepper "search-matches", label: "Matches in this conversation", current:, total: %>
  </div>
  <div id="messages-thread">…the cards…</div>
<% end %>
```

The mailbox's stepper (`common/messages/_messages_panel`), on a thread opened from a search whose
messages show a mark. Its stops are the cards holding a `mark.search-hit`, top to bottom; the
current one is the card with `data-landing`. `#next` and `#previous` move that attribute (the
card's ring) round past either end, rewrite the count and bring the card into view with
`scrolling.js`'s `reveal`, the pane first from lg, as the landing does but at once: a second step
taken while a smooth scroll still ran would find its card passing through the screen and stay put.
`review_pane_controller` keeps `data-landing` and the marked bodies through the cards' read-state
morphs, and through a morphing refresh of the page, which draws the count anew at the landing:
`#show` reads it again from the ring on `turbo:morph`, so the stops and the current one last while
the thread is open.

**Measuring it:** `window.scrollY` stays `0` in this application — `body` is `h-dvh` and the scroller
is an inner `div.drawer-content`. Read `document.querySelector(".drawer-content").scrollTop` instead.

### frame-refresh (Stimulus)

**File:** `app/javascript/controllers/frame_refresh_controller.js`

```erb
<%= ui_form(member, form_url,
            data: { controller: "frame-refresh",
                    frame_refresh_url_value: people_leadership_ledger_form_parts_path }) do |f| %>
  <%= f.select :team_id, options, { label: "Team" },
               { data: { action: "change->frame-refresh#refresh",
                         frame_refresh_frame_param: "leadership-member-ranger",
                         frame_refresh_fields_param: %w[team_id person_id] } } %>

  <%= turbo_frame_tag "leadership-member-ranger" do %>
    <%= render "people/leadership_ledger/ranger_field", member:, team_members:, selected_person: %>
  <% end %>
<% end %>
```

Redraws one Turbo Frame inside a form when a field changes without submitting the whole form, so every other
field keeps what was typed. Put `data-controller="frame-refresh"` and `frame_refresh_url_value` on the form, and
put `change->frame-refresh#refresh` with `frame_refresh_frame_param` (the target frame's DOM id) and
`frame_refresh_fields_param` (a Ruby array of field names, which Rails serializes as JSON) on the triggering
field. On change, the controller finds each control inside its element whose `name` ends with `[<name>]`, sends
its current value as the query parameter `<name>` to the endpoint URL, and sets the target frame's `src`.
Optionally pass `frame_refresh_clear_param: true` (default `false`) to clear every `<select>` inside the target
frame to `""` after building the URL and before setting `src`, so a previous selection cannot be submitted while
the frame is loading or if the request fails.

The endpoint must answer with `render layout: false` containing a `turbo_frame_tag` with that same frame id (one
endpoint can render several frames and Turbo swaps only the matching one). The frame's partial builds its own
`fields` block (`fields :scope, model:, builder: AppFormBuilder`) so the initial form render and the frame
endpoint produce the exact same markup and input names.

Without `keepPick`, a control inside the frame is replaced by the answer, so a value the reader changes there
while the frame is still loading is lost and the control shows what the answer carries (keep a field the reader
edits outside the frame where that matters). When paired with `frame_refresh_clear_param: true`, adding
`data: { action: "turbo:before-frame-render->frame-refresh#keepPick" }` on the `turbo_frame_tag` keeps any
`<select>` value picked while loading if the answer's `<select>` offers that value, and otherwise leaves the
answer's selection alone.

In use on Scheduling › Slots (`app/views/scheduling/slots/_form.html.erb`, endpoint
`Scheduling::SlotsController#link_options`, frame `slot-link-options`), Scheduling › Add Trainer/Training or Mentor/Mentee Pairs
(`app/views/scheduling/slot_pairs/new.html.erb`, endpoint `Scheduling::SlotPairsController#partner_options`, frame
`slot-pair-partner`, with `clear` and `keepPick`), and Leadership › Leadership Ledger
(`app/views/people/leadership_ledger/_form.html.erb`, endpoint `People::LeadershipLedgerController#form_parts`, frames
`leadership-member-ranger` and `leadership-member-cycle`).

---

## Color Variants

Most components accept a `variant:` parameter with these values:

| Variant | Color | Use Case |
|---------|-------|----------|
| `:primary` | Signal Blue (brand) | Primary actions, info |
| `:secondary` | Neutral gray | Secondary actions, default state |
| `:success` | Green | Completed, approved, positive |
| `:warning` | Amber/yellow | Pending, caution, attention needed |
| `:error` | Red | Error, destructive, urgent |
| `:info` | Blue | Information (limited use) |
| `:tertiary` | Transparent | Alias of `:ghost` (legacy) |
| `:dark` | `btn-neutral` | Dark-chrome contexts only |
| `:ghost` | Transparent | Minimal buttons |

## Button Sizes

| Size | Text Size | Use Case |
|------|-----------|----------|
| `"xs"` | `text-xs` | Icon-only, compact sidebars (avoid for user-facing text) |
| `"sm"` | `text-sm` | Default, most buttons |
| `"base"` | `text-base` | Larger emphasis |
| `"lg"` | `text-lg` | Hero CTAs |
| `"xl"` | `text-xl` | Extra large prominence |
