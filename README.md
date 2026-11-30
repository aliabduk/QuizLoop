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

In Admin, add a subject and chapter, or choose Excel import to download a workbook. Use one question per row and put the correct answer in Option A. Leave Deck blank for chapter-level questions. New Supabase projects start with an empty question bank. Browser-only sample attempts from the old demo are separate from authenticated records.

To verify the deployment, import one question as admin, assign the subject to an exam and approve the student for that exam under Admin → Users, answer it using that student account, then sign in as the same student on another device and check the chapter progress. The student account should have no Admin tab. After changing Vercel environment variables, redeploy.

## Local build

With Node.js 20+ and the two environment variables set, run `node build.mjs`, then serve dist/ using a local static web server. No npm dependencies are required.

## Upgrading an existing installation

Run supabase/upgrade_quiz_loop.sql once in the existing Recall Studio / Quiz Loop database before deploying the updated frontend. For a fresh installation run supabase/setup.sql instead. Keep your existing project URL, public key and admin account. The schema and RPC prefixes remain recall for compatibility.

## Set up exam enrollment

1. Open **Admin → Exams** to create exams. Drag a subject from the side panel onto an exam, or use its **Add subjects** button. Remove an assignment using the × on its subject chip.
2. Learners can request enrollment on sign-in or from **My account**. Under **Admin → Users**, choose **Review** or **Edit**, select a role, tick one or more exams, and save. The learner’s exam selector switches the catalogue, practice pool, insights and quizzes to the selected exam. A learner’s earlier single-exam assignment migrates automatically.
3. Exam admins can add questions to their active exam. The super admin can create shared questions or select one exam as the audience. **Suspend** pauses an account while retaining assignments and history. **Restore** reinstates the existing permissions.
4. In **Admin → Catalogue**, browse the three searchable columns: Subjects, Topics (chapters), and Decks. Drop a topic on a subject or a deck on a topic. Drop a deck on a subject to select or create its destination topic. The **Move** button supports the same existing destinations without dragging. Select decks and choose **Merge selected**, then choose the surviving deck. A conflicting name or prompt rolls back the entire operation. Cross-subject moves change which exams can see shared content.
5. **Add question** and **Excel upload** are independent admin pages. **Review queue** groups flags and written error reports by question. Each report can be corrected or resolved separately.

**Existing installations.** A sole legacy administrator becomes super admin automatically. With zero or multiple legacy administrators, run the SQL in step 6 of Deploy for the intended owner. Other accounts require explicit exam assignments. Existing subjects start without exam mappings. Set these up before inviting learners back. Re-running the upgrade retains exam mappings and assignments.

## Practice, quiz and corrections

Practice draws one eligible card at a time. Each ten practice answers on the learner’s local day target six new, three previously wrong and one previously correct question. The daily position follows the account across sessions. Unavailable buckets yield to overdue reviews first, then new questions. Subject, chapter and deck sessions use the same rule within the selected scope. Practice continues until the learner exits or the scope has no eligible cards.

A wrong answer clears the correct streak, including on a learned question, and makes the card eligible again after 10 minutes. Three consecutive correct scheduled answers mark it learned. After successive correct answers the waits are 1, 3, 7, 14, 30 and 60 days, then 60 days after each further success. Existing due dates and streaks carry forward until the next answer. The percentage is learned questions divided by all questions. Green indicates learned, red indicates attempted and still learning, and grey indicates unseen.

Once every question in a deck has been attempted, its detail screen offers Reset deck progress. This restarts that learner’s schedule, preserving historical attempts and personal saved items.

Flag sends a question to the super admin’s Review queue and adds it to the learner’s flagged list. Saving a correction there clears the flags for that question. Save is personal. Report error accepts a written note and appears in the same Review queue.

Under Admin → Catalogue, rename, delete or merge subjects, chapters and decks. Merge preserves question IDs and learner progress, combining same-named child containers. If two questions have the same prompt in the destination, the transaction stops so the administrator can reconcile the duplicate. Deletion removes descendant questions and their practice histories for all learners. Existing timed quizzes retain their original snapshots.

A timed quiz draws up to 100 distinct questions from selected subjects, spreading them across the subjects as availability permits. New selections save to Supabase. You can leave and resume while the timer continues. At the deadline the server stops accepting answers. Quiz scores are separate from practice scheduling. Starting a new quiz replaces the previous quiz result for that user.
