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

A wrong answer clears the correct streak, including on a learned question, and makes the card eligible again after 10 minutes. Three consecutive correct scheduled answers mark it learned. After successive correct answers the waits are 1, 3, 7, 14, 30 and 60 days, then 60 days after each further success. Existing due dates and streaks carry forward until the next answer. The percentage measures coverage (attempted at least once in the current cycle divided by all visible questions). The three compact counts show learned, in progress, and new. Green indicates learned, red indicates attempted and still learning, and grey indicates unseen.

Once every question in a chapter has been attempted, its detail screen offers Reset chapter progress. This restarts that learner’s schedule, preserving historical attempts and personal saved items.

Flag sends a question to the super admin’s Review queue and adds it to the learner’s flagged list. Saving a correction there clears the flags for that question. Save is personal. Report error accepts a written note and appears in the same Review queue.

Under Admin → Catalogue, rename, delete or merge subjects and chapters. Merge preserves question IDs and learner progress, combining same-named child containers. Deletion removes descendant questions and their practice histories for all learners. Existing timed quizzes retain their original snapshots.

A timed quiz draws up to 100 distinct questions from selected subjects, spreading them across the subjects as availability permits. New selections save to Supabase. You can leave and resume while the timer continues. At the deadline the server stops accepting answers. Quiz scores are separate from practice scheduling. Quiz → History keeps completed and expired attempts for the selected exam, including score, accuracy among answered questions, omissions and chapter results. The single surviving run from older installations is labeled Earlier quiz when its exam is unknown. Previously overwritten results cannot be recovered.

Changing an answer key regrades recorded practice choices. For affected learners the current correct streak and due time are recalculated from the latest attempt in the current cycle. Earlier versions did not record reset times, so the upgrade starts each legacy cycle at its known recorded streak. Correction of wording alone keeps practice schedules intact. Timed quiz history applies key corrections to matching option snapshots. Opening the header bell shows in-app corrections for questions the learner flagged and can still access, including the current answer and explanation.

Insights prioritizes due chapters with repeatedly missed questions or weak repeat-attempt accuracy during the last 30 days. Revise opens due reviews in that chapter. The report also compares consecutive seven-day periods, shows daily practice and active days, and separates repeat-attempt accuracy from coverage. Saved questions can be searched, filtered by chapter and practised when eligible.

## Engineering figures and short revision plans

In Admin → Add question, attach a PNG, JPEG or WebP of up to 1 MiB to the prompt, the explanation, or both. Add a caption describing the apparatus, axes, units or dimensions. The super admin can update existing questions from Catalogue → chapter → Edit question. Learners can tap a figure to inspect the full-size image. Practice feedback and completed quizzes show solution figures. Excel exports include a Figures worksheet with the image data, so reimporting the workbook restores the attachments and captions.

On Dashboard, select Short revision plan and choose 5–60 minutes. The preview lists the chapters and the number of reviews, repeatedly missed questions and new questions. Due reviews take priority, starting with questions missed at least twice in the last 30 days. When both pools have enough questions, every fifth slot introduces a new question. The planner starts at 90 seconds per question. After five valid practice timings, it uses the median of up to 40 recent answers plus 15 seconds for feedback. It skips scheduled questions that are not due and allows the current question to be completed when the time runs out. Daily practice remains open-ended.

For an existing installation, run supabase/upgrade_quiz_loop.sql in the Supabase SQL Editor, then redeploy the web app. The migration preserves existing question IDs. Figures are stored privately in the database and identical files share storage.
