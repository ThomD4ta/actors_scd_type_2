TL;DR — SCD Snapshot 2021 from raw actor_films table

We take the Actors table (current state 2021) and compare it with the existing history in actors_history_scd.

For each actor:

If they did not exist → create a new streak from their start_year through 2021.

If they did not change (quality_class / is_active) → extend the last streak through 2021.

If they changed → close their previous streaks and open a new one for 2021.

If there was inactivity before 2020 → generate a “gap record” filling those years.

Everything is combined into a final snapshot with streaks ordered by actor and year.

The result: a complete, clean, and consistent history, ideal for audits, analytics, or loading into an SCD system.