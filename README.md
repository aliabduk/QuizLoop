# Quiz Loop on Vercel and Supabase

Vercel serves the Android-friendly frontend. Supabase Auth manages accounts. Supabase Postgres stores the question bank, attempts and individual revision schedules. The frontend uses authenticated database functions. The private recall schema does not need to be exposed in the Data API.

## Deploy

1. In your Supabase project's SQL Editor run the complete supabase/setup.sql. For an existing Quiz Loop database, use the same project to retain questions and progress. Enable email/password authentication and the Data API with public in its exposed schemas.
2. Extract this ZIP and commit its contents to a GitHub repository. Place vercel.json, build.mjs, web/ and supabase/ together at the repository root.
3. Import the repository into Vercel. Choose Other for the framework and the repository root for Root Directory. The included vercel.json sets the build command and output directory. All browser libraries are bundled.
4. Before deploying, add SUPABASE_URL (the project HTTPS URL) and SUPABASE_PUBLISHABLE_KEY (the public key starting with sb_publishable_) to Production. Configure Preview separately if you use preview deployments. These two values are shipped to the browser. Keep database passwords, service-role keys and secret keys out of the frontend.
5. Deploy. In Supabase Authentication → URL Configuration, set Site URL to the final production HTTPS origin. Enable new-user signups if students will register themselves. With email confirmation enabled, configure email delivery for your intended users.
6. Open the Vercel app, create your account and confirm the email if requested. Copy your UUID from Supabase Authentication → Users and run the following once in SQL Editor with your real UUID. Reload the app to access Admin as the super admin. The database allows one super admin.

```sql
insert into recall.super_admin (user_id)
values ('YOUR-USER-UUID')
on conflict do nothing;
```

## First use

In Admin, add a subject and chapter, or choose Excel import to download a workbook. Use one question per row and put the correct answer in Option A. Questions belong directly to chapters. Older workbooks with a Deck column are accepted. New Supabase projects start with an empty question bank. Browser-only sample attempts from the old demo are separate from authenticated records.

To verify the deployment, import one question as admin, assign the subject to an exam and approve the student for that exam under Admin → Users, answer it using that student account, then sign in as the same student on another device and check the chapter progress. The student account should have no Admin tab. After changing Vercel environment variables, redeploy.

## Local build

With Node.js 20+ and the two environment variables set, run `node build.mjs`, then serve dist/ using a local static web server. No npm dependencies are required.

## Upgrading an existing installation

Run supabase/upgrade_quiz_loop.sql once in the existing Recall Studio / Quiz Loop database before deploying the updated frontend. For a fresh installation run supabase/setup.sql instead. Keep your existing project URL, public key and admin account. The schema and RPC prefixes remain recall for compatibility.

## Set up exam enrollment

1. Open **Admin → Exams** to create exams. Drag a subject from the side panel onto an exam, or use its **Add subjects** button. Remove an assignment using the × on its subject chip.
2. Learners can request enrollment on sign-in or from **My account**. Under **Admin → Users**, choose **Review** or **Edit**, select a role, tick one or more exams, and save. The learner’s exam selector switches the catalogue, practice pool, insights and quizzes to the selected exam. A learner’s earlier single-exam assignment migrates automatically.
3. Exam admins can add questions to their active exam. The super admin can create shared questions or select one exam as the audience. **Suspend** pauses an account while retaining assignments and history. **Restore** reinstates the existing permissions.
4. In **Admin → Catalogue**, choose a subject to see its chapters. Open a chapter to see its questions, or move and merge chapters using their card actions. Moving a chapter across subjects changes which exams can see its shared questions.
5. **Admin → Excel import & export** provides the Excel template and upload. The super admin can export every question, including unmapped subjects and exam-specific questions. Each row has the correct answer in Option A. The optional Exam column preserves the audience by exam name. A blank Exam cell in a super-admin import means shared. If importing into another installation, create the referenced exams and subject mappings first. Rows without an Exam column follow the chosen audience. Imports validate the workbook first and save batches of 500. Reimporting skips matching content in the same chapter and audience. Select the file again to restart a cancelled import.
6. **Review queue** groups flags and written reports by question.

The chapter-only upgrade keeps existing question IDs and learning history, including separate records that had the same prompt in different decks. Former deck bookmarks open their parent chapter. The workbook exports question content and exam audiences. User accounts and practice histories stay in the database.

**Existing installations.** A sole legacy administrator becomes super admin automatically. With zero or multiple legacy administrators, run the SQL in step 6 of Deploy for the intended owner. Other accounts require explicit exam assignments. Existing subjects start without exam mappings. Set these up before inviting learners back. Re-running the upgrade retains exam mappings and assignments.

## Practice, quiz and corrections

Practice draws one eligible card at a time. Each ten practice answers on the learner’s local day target six new, three previously wrong and one previously correct question. The daily position follows the account across sessions. Unavailable buckets yield to overdue reviews first, then new questions. Subject and chapter sessions use the same rule within the selected scope. Practice continues until the learner exits or the scope has no eligible cards.

The scheduling rules below apply to both standard practice and No pen & paper.

Once every question in a chapter has been attempted, its detail screen offers Reset chapter progress. This restarts that learner’s schedule, preserving historical attempts and personal saved items.

Flag sends a question to the super admin’s Review queue and adds it to the learner’s flagged list. Saving a correction there clears the flags for that question. Save is personal. Report error accepts a written note and appears in the same Review queue.

Under Admin → Catalogue, rename, delete or merge subjects and chapters. Merge preserves question IDs and learner progress, combining same-named child containers. Deletion removes descendant questions and their practice histories for all learners. Existing timed quizzes retain their original snapshots.

A timed quiz draws up to 100 distinct questions from selected subjects, spreading them across the subjects as availability permits. New selections save to Supabase. You can leave and resume while the timer continues. At the deadline the server stops accepting answers. Quiz scores are separate from practice scheduling. Quiz → History keeps completed and expired attempts for the selected exam, including score, accuracy among answered questions, omissions and chapter results. The single surviving run from older installations is labeled Earlier quiz when its exam is unknown. Previously overwritten results cannot be recovered.

Changing an answer key regrades recorded practice choices. For affected learners the current correct streak and due time are recalculated from the latest attempt in the current cycle. Earlier versions did not record reset times, so the upgrade starts each legacy cycle at its known recorded streak. Correction of wording alone keeps practice schedules intact. Timed quiz history applies key corrections to matching option snapshots. Opening the header bell shows in-app corrections for questions the learner flagged and can still access, including the current answer and explanation.

Insights prioritizes due chapters with repeatedly missed questions or weak repeat-attempt accuracy during the last 30 days. Revise opens due reviews in that chapter. The report also compares consecutive seven-day periods, shows daily practice and active days, and separates repeat-attempt accuracy from coverage. Saved questions can be searched, filtered by chapter and practised when eligible.

## Engineering figures and short revision plans

In Admin → Add question, attach a PNG, JPEG or WebP of up to 1 MiB to the prompt, the explanation, or both. Add a caption describing the apparatus, axes, units or dimensions. The super admin can update existing questions from Catalogue → chapter → Edit question. Learners can tap a figure to inspect the full-size image. Practice feedback and completed quizzes show solution figures. Excel exports include a Figures worksheet with the image data, so reimporting the workbook restores the attachments and captions.

On Dashboard, select Short revision plan and choose 5–60 minutes. The preview lists the chapters and the number of reviews, repeatedly missed questions and new questions. Due reviews take priority, with extra priority for unrecovered repeated misses. When both pools have enough questions, every fifth slot introduces a new question. The planner starts at 90 seconds per question. After five valid practice timings, it uses the median of up to 40 recent answers plus 15 seconds for feedback. It skips scheduled questions that are not due and allows the current question to be completed when the time runs out. Daily practice remains open-ended.

For an existing installation, run supabase/upgrade_quiz_loop.sql in the Supabase SQL Editor, then redeploy the web app. The migration preserves existing question IDs. Figures are stored privately in the database and identical files share storage.

## Practice without pen and paper

Choose **No pen & paper** from the dashboard, a subject or a chapter. Answers count towards the same exam schedule, target and weekly rhythm as ordinary practice. The filter applies to both due and new questions, including the preloaded question. When the eligible pool runs out, the session ends.

In Add question, Edit question or Excel, use the optional **Question type** field.

| Excel value | Example | Travel practice |
|---|---|---|
| conceptual | Which property is intensive? | Included |
| mental | Which is larger, 1 MPa or 1 kPa? | Included |
| written | Calculate shaft diameter from torque and allowable stress. | Excluded |
| Blank | An existing, unclassified question | Included only when its English wording suggests a concept and passes the calculation screen |

Automatic classification is deliberately conservative. Explicitly mark conceptual formula questions, non-English prompts or questions with numbers when they can be answered mentally. Ordinary practice includes every type. The app needs connectivity to fetch and record answers.

**Concept** is a separate, optional chapter-level label such as “Angle of twist”. Suggested labels come from that chapter. Learners see it after an answer and in Saved. Excel recognises optional headings regardless of case. Reimport compares chapter, trimmed prompt and exam audience, fills missing metadata and keeps existing nonempty labels and types. Existing same-prompt variants retain their question IDs. For edits to existing content, use the question editor.

## Scheduling rules

Correct answers usually add one point of strength. With eight qualifying samples, a correct response taking more than twice the median of the last 40 timed correct responses in that chapter earns half a point. Valid active times range from 3 to 600 seconds. Floor the strength to obtain the stage. A correct answer at stage 0 or 1 waits one day. Stages 2–6 wait 3, 7, 14, 30 and 60 days respectively. Fast answers earn one point. A card is learned when its stage and its consecutive-correct count both reach three.

| Stage before a miss | Stage after a miss |
|---|---|
| 0–1 | 0 |
| 2–3 | 1 |
| 4 | 2 |
| 5–6 | 3 |

Two prior misses within 30 days lower the result by one more stage, down to zero. Each miss clears the correct streak and schedules a single random wait of 10–20 minutes. Reusing the attempt token retains that wait. An eligible miss from the past 24 hours takes priority over the daily mix. Three misses within 60 days make a card stubborn until three consecutive correct answers. Feedback can acknowledge recovery, including the first three-answer recovery from a stubborn card.

**Exam date.** With D days remaining, the maximum interval is the larger of one day and floor(0.4 × D). During the final 14 days the factor becomes one third. For example, 30 days remaining gives a 12-day maximum. The constants are in recall.interval_cap. Date changes adjust up to 1,000 schedules immediately. Further peeks adjust up to 100 at a time. Clearing the date restores the stored uncapped due times in batches. An exam date in the past retains a one-day ceiling until cleared. The daily target combines remaining unseen questions divided across available days with reviews due through the end of today. Practice continues past the target.

New cards favour started chapters below 60% coverage, then weightage and weakness. Recent chapters and concepts guide diversification. New question types are ordered from conceptual through mental to written. For timed quizzes, a named concept contributes at most max(2, ceil(quiz length / 4)). If the pool cannot supply enough questions within the cap, choose a shorter quiz or more subjects. Plans currently take at most two questions per named concept in the **whole plan**. This stricter choice may shorten a plan in a bank with few concepts. Untagged questions are independent.

**Retention and readiness in Insights.** Freshness is the remaining fraction of the scheduled interval, clipped to 0–1. The dashboard focuses on practice, today’s target and subject search. The exam countdown, readiness and weekly rhythm are in Insights. Rescue normally requests five cards, with up to ten supported by the RPC. A near-due early rescue requires the same last-answer timestamp the plan observed. The short wait following a wrong answer still applies.

Readiness weights chapter mastery by its editable weightage (zero or blank uses one). Mastery combines learned coverage (40%), 30-day repeat accuracy (30%, one prior hit and one prior miss for smoothing) and mean attempted-card freshness (30%). Unstarted chapters contribute zero. The first score each local day provides the comparison for a future day. On a missing day the delta uses the closest earlier snapshot. The weekly goal defaults to four study days and accepts three through seven. Three practice answers make a day active. One intervening gap per week can be covered by active neighbours. Quick 3 requests three available cards.

**Practice speed.** A peek reads the slot from committed attempts and consumes no slot. Grading checks due status again under the learner lock. Preloads belong to the session that requested them. The in-memory 20 MiB figure cache shares concurrent requests and evicts the least recently used item when full. Save/Flag update immediately and roll back on failure. Desktop shortcuts are 1–4 or A–D, Enter/Space, S and F. Optional auto-advance waits 1.5 seconds after a correct answer. Tap the feedback text to keep reading. Excel loads on demand and KaTeX uses deferred loading.

## Migration and performance verification

Run either SQL entry point before deploying the frontend. Both contain the same transaction. Old practice rows lacked an exam identifier. Exam-specific questions follow their own exam. Shared questions use the learner’s mapped active enrollment, a mapped enrollment or an admin assignment, in that order. Remaining unmatched history stays in the unassigned workspace. Each legacy attempt belongs to one exam. This avoids inflating practice totals across overlapping exams. Review ambiguous multi-exam users on a staging copy.

The dashboard maintains counts per chapter and audience on question changes. The bootstrap response packs chapter statistics into positional arrays. Exam-scoped time, question-history and due indexes support learner lookups. The new-question selection still ranks candidates across eligible chapters, so its cost depends on bank size and scope.

**Benchmark status.** Before/after PostgreSQL timings remain unmeasured. The build environment had no PostgreSQL server. The included harness creates temporary databases, seeds 20,000 questions, 50 learners, 30,000 progress rows and 90,000 attempts, executes the four EXPLAIN ANALYZE queries, reruns the upgrade and tests a fresh install. On a disposable local PostgreSQL cluster, provide roles named anon and authenticated and a database owner able to create databases. Run the following from the project root. The original V6 SQL is the comparison baseline. The output includes nested plans where auto_explain is installed.

```sh
bash tests/benchmark.sh /path/to/V6/supabase/setup.sql > benchmark.log 2>&1
```

The browser smoke check used a mocked RPC transport at 360 px. It covered the travel scope, focus retention, incremental feedback, keyboard Next, preload reuse, a shared figure and deferred Excel. Production SQL, two-device races and delivery to a physical device still need integration verification. See TEST_CHECKLIST.md.

## Optional study reminders

Vercel continues to host only static assets. Supabase Cron evaluates reminder eligibility every 15 minutes. A private database function queues an HTTPS request through pg_net to the study-reminder Edge Function. The Edge Function uses native Web Crypto for VAPID signing and payload encryption. This keeps delivery credentials on the server and avoids a separate Vercel cron service.

1. Generate a P-256 VAPID key pair in a private environment. The public key is the uncompressed 65-byte EC point in base64url form. The private key is the base64url JWK d value. Generate a separate random bearer secret for the sender.
2. Add **VAPID_PUBLIC_KEY** to the Vercel build environment and redeploy. Leaving it blank keeps the rest of the app available. In Supabase Edge Function secrets, set **VAPID_PUBLIC_KEY**, **VAPID_PRIVATE_KEY**, **VAPID_SUBJECT** (a mailto contact or HTTPS URL) and **REMINDER_SECRET**. Only the public key belongs in the frontend.
3. Deploy with `supabase functions deploy study-reminder --no-verify-jwt`. The function checks the dedicated bearer secret itself. Enable pg_cron, pg_net and Vault in the Supabase project. Store the full HTTPS Edge Function URL in Vault under **recall_push_url** and the matching bearer secret under **recall_push_secret**.
4. Add the named cron job once. Supabase installations with Cron enabled can schedule it in SQL.

```sql
select cron.schedule('quiz-loop-reminders','*/15 * * * *','select recall.send_reminders()');
```

The sender selects the most recently registered device, chooses the selected reminder time or the most frequent local study hour over 30 days (minimum ten attempts, fallback 19:00) and skips the learner after any practice today. Eligible conditions are five due cards, three fading cards or an exam within 14 days. Quiet hours run from 22:00 until 07:00. A queued delivery reserves the day and counts towards the three-per-week limit, even if transport subsequently fails. This favours avoiding duplicate messages. The next execution processes 404/410 responses and removes expired endpoints. Learners can also start a rescue from Revise next in Insights.

On iOS/iPadOS, Web Push requires a supported Home Screen installation. Permission is requested in response to the learner enabling the toggle. Only common browser push provider HTTPS endpoints are accepted. Bump the service worker cache constant whenever static assets change.

[Supabase scheduled Edge Functions](https://supabase.com/docs/guides/functions/schedule-functions) · [WebKit Home Screen push](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/)

## Syllabus and weekly planning

For an installation already running the version supplied with this update, run
`supabase/weekly_syllabus.sql` in the Supabase SQL editor, then redeploy the
frontend. For a new project, follow the original setup using the updated
`supabase/setup.sql`, which includes this migration.

Open **Syllabus → Import syllabus** as an administrator. Download the Excel
template there, or upload an XLSX, XLS or CSV with these columns.

| Subject | Deck | Topic | Marks |
| --- | --- | --- | --- |
| Industrial Engineering | Linear Programming | Duality | 4 |
| Industrial Engineering | Linear Programming | Sensitivity analysis | 6 |

These marks illustrate the format. Enter the marks from your exam syllabus.
The importer reads the first worksheet. Subject and Deck are required. Chapter
is accepted as the column name for Deck. With only subject and deck, the deck
itself becomes a trackable topic. For a chapter-level mark allocation, use one
row for the chapter or apportion the marks across its topics. Missing marks
remain unknown. Reimporting matching names updates supplied marks and preserves
reading status and personal ratings. The whole import commits together.

The app uses a chapter as its practice unit. Import creates or reuses the subject,
chapter and matching deck without requiring any questions. In the existing
question importer use the same Subject and Chapter, and set Concept to the
syllabus Topic for topic-level question coverage. Untagged questions still count
toward chapter progress. A super admin can choose an exam to map subjects and
assign the outline. Exam admins import into their mapped subjects. Existing
shared-subject creation permissions still apply.

Learners mark reading complete and choose a personal difficulty level from 1 to
5 per topic. The plan initially uses 60 minutes per study day, the existing
weekly study-day goal and up to three focus chapters. Pins stay until removed.
Other assigned chapters enter the queue automatically. The planner prioritises
harder pending topics, includes due reviews, and uses topic marks times personal
difficulty to apportion time. Unrated topics use 3 and missing marks use 1.
A small allowance remains for zero-mark topics. Scheduled days and available
minutes recalculate from current activity. Practice answers with recorded timing
use those seconds. Untimed answers, including quiz picks, use an estimated 90
seconds each. Reading completion is tracked separately.

General, subject, quick, paperless, timed and rescue practice select a single
chapter before starting. Explicitly configured quizzes can still span subjects.
Submitted or expired quiz picks feed the same attempt history as practice.
Unanswered items are skipped. Migration includes earlier completed/expired
quizzes with surviving questions. Legacy runs lacking an exam use the existing
question-to-exam inference. Correct early quiz answers count as activity without
pushing a future review later. Incorrect quiz answers become due after ten
minutes. Repeated submissions reuse the same attempt identity.

Run the planner regression checks with `node tests/weekly-plan.cjs`.
A transactional Supabase integration fixture is provided at
`tests/weekly-syllabus.sql` for use on a disposable database after setup.
