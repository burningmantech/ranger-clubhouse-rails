# Clubhouse 3

Volunteer coordination for the Black Rock Rangers. This file is the shared vocabulary for the
domain and for the seams being introduced by in-flight architecture work. Use these terms exactly;
prefer them over the listed synonyms.

## Language

### Time & year

**Present year**:
The year the present instant falls in (`Current.year`) — the live operating year.
_Avoid_: current year (ambiguous with viewed year).

**Viewed year**:
A year a user is deliberately looking at (e.g. 2024 records browsed in 2026), sourced from params via
`setup_year`. Independent of the present instant; threaded as a plain Integer, never folded into it.
_Avoid_: selected year, current year.

**Present instant** (`Current.time`):
The instant the app treats as now — Groundhog-Day aware, with `Current.year` and `Current.today` derived
from it so they cannot skew. Read it inline where it is needed; it is not threaded through call chains.
A NON-present instant travels as a plain zone-aware `now:` timestamp, and exactly one method takes one:
`SignInBlocker.check`, so `ShiftManage`'s backdated check-in evaluates slot timing and the training year
against the instant the shift actually started in (the New Year's Eve case).
_Avoid_: EventContext (rejected — it is the present instant, not the viewed year), clock service,
RequestClock (rejected — a passable clock value object; every production caller passed the default).

**Groundhog Day clock** (GHD):
Production mode pinning the app to a fixed instant via `RANGER_CLUBHOUSE_GROUNDHOG_DAY_TIME`. It is honoured
inside `Current#time`, which is why the present instant is read there and never from `Time.zone.now`.

**Pseudo-parameterised module**:
A module that accepts a `now`/`relative_to`/`year` argument and then re-reads `Current` internally, so
the parameter does not actually control behaviour. A bug to close, not a pattern to keep — `SignInBlocker`
keeps its `now:` because it genuinely honours it; every parameter that did not was deleted.

### Scheduling

**Slot**:
A single staffable shift opening for a position.

**Venue**:
Where a slot may take place (`slot.venue`): Event Season (`event-season`, the default), Off-Season / Off-Playa
(`non-event`), Playa & Surrounding Area (`multisite`), Virtual / Online (`virtual`). Volunteers see it only
when it is virtual. Not the room a session meets in: a slot's description names that place, and the training
survey's "Venue Feedback" questions (`Survey`) rate it.
_Avoid_: venue for a session's room or site (say location); grouping venue-feedback survey answers by `slot.venue`.

**Split shift** (`ShiftManage.split`):
One shift ended and another started in a different position at the same moment, by Split Shift or Resume on the
check in/out pages. The two timesheet entries name each other in `previous_timesheet_id` and `next_timesheet_id`.
Shifts ended and restarted by hand are not linked, however close together.
_Avoid_: "resume" alone. While on duty, Resume starts a new entry; off duty, Resume Shift reopens the entry that
just ended (`ShiftManage.resignin`).

**Parent / child slot**:
Two linked slots whose signups share capacity — combined signups cannot exceed the parent's max.

**Slot capacity rule** (`Scheduling::SlotCapacity`):
The one authoritative implementation of parent/child/trainer-multiplier capacity math.
_Avoid_: re-deriving the count fold inside Management, Query, and Slot separately.

**Display rollup vs write preview**:
The two faces of the capacity rule. Display rollup = how full a linked pair is right now (raw counts, no +1).
Write preview = would adding one seat overflow, and did it just fill the last spot (+1). Same rule, different
numbers — collapsing them changes observed UI counts.

**Signup intake** (`Scheduling::Signup`):
The deep module that adds/removes one person to/from one slot — permission, force, capacity preview, the
locked transactional write, post-commit effects. Bulk per-`person_id` removals live in `Signup::Bulk`.
_Avoid_: Scheduling::Management (the scattered predecessor).

**Shift type** (`ShiftCoverageGroup`):
One kind of shift the Shift Coverage report runs for, such as Command or Green Dot. Its period positions set the
report's rows; its posts are the columns.
_Avoid_: group, coverage group (the table's name, not the word users see).

**Post** (`ShiftCoveragePosition`):
One column of the Shift Coverage report: positions read together, named by callsign or only counted.
_Avoid_: column, coverage position.

### Ticketing

**TRS format** (`TrsFormat`):
One of the ticket vendor's three TRS import templates (Paid & Gift Tickets, Unpaid, LSD): the CSV columns a TRS
export carries, in order. Each export filter is tied to one.
_Avoid_: export format array, template (the vendor's file, not our row).

**Source** (of a TRS format column):
What fills the column: a detail of the person (First Name, Notes) or how many of one item they have (Special
Price Tickets, Setup Access Pass · Aug 14). A column with no source is exported empty. People see the label
(`TrsExport.source_label`); the stored key (`first_name`, `sap_0814`) stays in code.
_Avoid_: key (in anything a person reads).

### Dashboard

**Milestones**:
The rich per-person fact bundle built once per dashboard request; also the input the task partials read.
_Avoid_: deleting it — the view still needs it.

**Dashboard facts** (`DashboardFacts`):
The small, substitutable fact set a dashboard task is evaluated against (scalars + `now`); deep for scalars,
by-reference for rich objects. These are *task facts*, distinct from the *view facts* (raw Milestones+Person)
the partials read.

**Dashboard task / Verdict**:
A task is a pure rule `facts -> Verdict`, where a Verdict (`DashboardTaskResult`) is one of nine statuses plus
a partial name. _Avoid_: the dead `#process` lifecycle method.

**Path-scoped period gating**:
Period / skip-period filtering applies only on the ranger/echelon path, never applicant/auditor — their
`skip_period` declarations are intentionally inert.

**Gate cascade**:
The applicant/auditor sequencing rule: once an earlier group is incomplete, later actionable steps demote to
not-available. Carried via `prev_completed`.

### Training

**Trainee status** (`TraineeStatus#status`):
The verdict a trainer records for one trainee at one training session: `pending` (not yet scored, the
default), `passed`, `no-show` or `not-passed`. A pending row reads exactly like no row. Only a pass trains
anyone; an entered no-show or not-passed is final at once, and the 72-hour grace period covers only a
session no one has scored. The session roster (`TrainingSession::Trainee`) and the training-history rows
carry it as `training_status`, because their `status` is the person's.
_Avoid_: pass/fail (there are four outcomes).

**Training status** (`Training::EducationInfo#status`):
A person's standing in one training for a year, derived from their trainee statuses, trainer attendance and
sign-ups: `pass`, `fail`, `pending`, `no-show` or `no-shift`. It is what the dashboard and the event-info
pages read. `no-show` is reserved for a trainer who missed teaching; a trainee no-show reads `fail`.
_Avoid_: calling it trainee status, which is the stored verdict it is derived from.

**Report verdict word**:
A word a report derives from trainee statuses for its own column or filter — People Search's
`passed`/`failed`/`pending`/`missing`, Intake's `trained`/`not passed`, Untrained People's `not_passed`
blocker, Graduation's `not-passed` eligibility. Never stored. Several share a spelling with a stored code
yet mean "anything but a pass".
_Avoid_: comparing one to a `TraineeStatus::STATUS_*` constant, or aliasing the two.

### ART mentoring

**Mentoring shift** (`ArtMentoring::Shifts::Group`):
One ART's mentee timesheet entries that started together: those signed in to the same mentee slot, or, with
no slot named, to the slot starting within an hour of the sign-in (the nearer of two). Entries matching no slot
cluster around the earliest of them. A mentor is on the mentoring shift when their own mentor-position entry
starts within that hour. The hour is these pages' own; Alpha Sign-Out and the Mentor Shift Report keep theirs.
Who is on it, needs a mentor or awaits a verdict is counted by entry, not by shift; a sign-in left open for a day
has ended. An entry with no walk needs a mentor, on shift or after, unless its mentee has already been promoted.
_Avoid_: "shift" alone, which elsewhere means a slot or one timesheet entry.

**Cheetah Cub** and **Cheetah**:
A Cheetah Cub is a retired Ranger walking one Cheetah Cub shift (`Position::CHEETAH_CUB`) to come back to active
status; the Cheetah (`Position::CHEETAH`) is the one mentor paired with them. The pairing, its result and notes
are one `person_mentor` row per Cub per year under the Cub position, with no `timesheet_id`. A Cub who passed is
graduated on Mentoring › Cheetah Cubs: `retired` becomes `active`.
_Avoid_: "mentee" and "mentor" on that page; "convert" for graduating, which is the Alpha pages' word.

**Walk** (`PersonMentor` with a `timesheet_id`):
One mentee's entry on a mentoring shift, paired with the mentors who walked with them: one row per mentor, up to
three, keyed by the mentee's `timesheet_id` and the `mentor_id`, the rows sharing one verdict, each mentor keeping
their own notes. A pass may be recorded with no mentor, and so may any verdict beside No mentors available:
one row naming none. A walk
outlives its entry: deleting the entry leaves the rows, shown as "Shift deleted" and still counted for each
mentor; an entry corrected onto another ART's mentee position takes its walk with it. Alpha mentor assignments are `person_mentor` rows too, with no `timesheet_id`.
_Avoid_: "assignment" for the row, which names the Mentor Assignment page and `ArtMentoring::Assignment`, the
object that writes walks.

**General note** (`PersonMentoringNote`):
What an ART's mentoring cadre notes about a mentee, tied to no mentor, shift, year or ART: every roster the
mentee is on lists all of them, newest first, with when and by whom. One is added with the roster's Save, and only
its author edits or deletes it.
_Avoid_: "cadre note", its name until 2026-10-28; a walk's notes, which are one mentor's about one mentee shift.

**Mentoring verdict** (`PersonMentor#status`):
How a walk ended: `pass`, `bonk`, `self-bonk` or `pending`, shown as Passed, Bonked, Self-bonked and Pending
(`MentorHelper::RESULT_LABELS`, the words Alpha mentoring uses too). An ART walk may also end `abstain` (Abstained:
the mentor declined to give a verdict) or `not-completed` (Not completed: the mentee did not complete the shift);
the Alpha pages never offer those two (`PersonMentor::ALPHA_STATUSES`). Pending is no verdict yet: a mentee paired
with a mentor awaits a verdict, once signed out, until another is recorded. Bonked counts include self-bonks;
Passed and Bonked counts include neither ART-only verdict.
_Avoid_: the dashboard's Verdict (`DashboardTaskResult`), a Report verdict word and Trainee status, which are
three other things.

### Leadership

**Leadership ledger** (`LeadershipMember`, `LeadershipLedger`):
The per-year record of who serves on Ranger cadres, delegations, and the Ops Team: at most one open `leadership_member` row per seat per ledger year, plus one ended row for each time they left the team within that year (rows for one seat and year differ by `end_date`).

**Event cycle / Ledger year** (`LeadershipMember.current_season`, `leadership_member.year`):
An event cycle (called "season" in code identifiers such as `current_season` and `left_mid_season?`) runs November 1 to October 31 of the following year and is named for the year it ends in (so the 2027 event cycle runs November 1, 2026 to October 31, 2027; owner, 2026-12-14). `LeadershipMember.current_season` returns the calendar year plus one from November 1 onward (`1992` through `current_season`), while the rest of the app keeps `Current.year`. It is only a label: nothing holds a row's dates to the event cycle; copying forward carries `join_date` (when the person first joined the cadre or delegation) and sets `start_date` (Event Cycle Start) to November 1 of `year - 1`.
_Avoid_: reading `LeadershipLedger.year_cycle` as the membership event cycle. It is the shorter window the 40-hours question asks about, November 1 of the year before through the Sunday eight days before Labor Day, and only that question's callout prints it.

**Seat** (`LeadershipMember#unique_membership`, `LeadershipLedger.copy_from_previous_year`):
A person or handle paired with a team or typed team name. Copying from the previous year skips a seat whenever any row already exists for it in the target year, open or ended.

**Current member / Former Member** (`LeadershipMember#former?`, `LeadershipMember#role_label`, `LeadershipMember#left_mid_season?`):
A current member has no `end_date`, displays their stored role (`LeadershipMember::ROLE_LABELS`) and `"current member"` in the End Date column (blank in CSV), while Event Cycle Days (`days`, floored at 0) counts from Event Cycle Start (`start_date`, on or before October 31 of `year`) to the earlier of `end_date || today` and October 31 of the row's year (`shown_end_date`). Any row with an `end_date` is a Former Member and displays `"Former Member"` regardless of its stored role; when `end_date` is before October 31 of the row's year (`left_mid_season?`), the End Date cell marks it `"left mid-cycle"`.

**Tenure** (`LeadershipMember#tenure_days`, `#tenure_parts`, `#tenure_text`, `#tenure_counted_from`, `#tenure_estimated?`):
Time from `join_date` to `end_date`, or to today for a current member, across all event cycles (not capped at the event cycle's last day), displayed in calendar years, months, and days (`"7y 6m 12d"`, dropping leading zero units) and exported in CSV as `Tenure`, `Tenure Days`, and `Tenure Estimated`. When `join_date` is blank, Tenure counts from `[start_date, LeadershipMember::TENURE_FALLBACK_START].compact.min` (`2015-11-01` or an earlier `start_date`) and is marked as an estimate; a negative difference (an older ended row with no `join_date`) is nil.

**Handle** (`LeadershipMember#handle`, `LeadershipMember#ranger?`):
The name recorded for someone with no Clubhouse account (`person_id` nil), shown with a "not ranger" badge. Only a handle row may store an `email` address.

**Typed team name** (`LeadershipMember#team_name`, `LeadershipMember#cadre_directory?`):
A plain text name for a leadership group with no Clubhouse team (`team_id` nil), such as the Ops Team, editable by Admins only. Its rows read "no" under Cadre Directory (`cadre_directory?`), which only says whether the row names a Clubhouse team; the Cadre Directory itself (`DirectoryReport`) never reads the ledger. Deleting a Clubhouse team (`TeamManagement.destroy`) moves its rows onto its title as a typed team name so the history survives.

### Messages

**Delivered** (`PersonMessage#thread_delivered?`, `person_message_member.last_delivered_message_id`):
An HQ or Event Management volunteer has handed the conversation over to the Ranger in person, tracked on the
member row (`last_delivered_message_id`, `delivered_at`, `delivered_by_person_id`) apart from read state.
Marking or unmarking delivery never changes `last_read_message_id`, so a delivered message stays unread on `/me`
until the Ranger opens it.
_Avoid_: treating delivered as read, or exposing delivery state on `/me`.

**Undelivered** (`PersonMessage.undelivered_for_person`, `PersonMessage#thread_undelivered?`):
A non-expired conversation holding at least one message written by someone else whose id is above both
`last_read_message_id` and `last_delivered_message_id`. A message the Ranger has already read is not
undelivered, even if HQ never marked it delivered; a reply that arrives after delivery makes the conversation
undelivered again. Drives Person › Messages, HQ › Messages, and the HQ shift page's callout and Deliver
Messages task.
_Avoid_: unread on Person or HQ (unread belongs to `/me`, and includes a never-read thread holding only the
person's own messages).

### Authorization

**Role gate** (`Authorization::RoleGate`):
A named, per-controller unit owning one permission's role rule, deny path, and deny message. ADMIN passes
implicitly unless `admin: false`.

**Year gate** (`Authorization::YearGate`):
A role-free current-year write gate — denies everyone, admins included, on a past year. Deliberately not a
Role gate, so the implicit-admin rule can't wrongly grant past-year writes.

**Two-tier deny**:
A deny destination that depends on a weaker permission — an editor-denied user who can still read goes back to
the inventory, otherwise home. Owned by the controller, named by `deny_to:`.

**`can?` affordance**:
The view-side helper that calls the *same* Role gate `permits?` the server guard uses, so the affordance and
the guard can never drift.
