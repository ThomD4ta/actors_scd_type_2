-- Step 5. Insert values for actor_id, films[], quality_class and is_active into actors table 
-- Use last_year vs this_year logic from 1970 to 2021 
-- With generate_series - more accurate

-- 1) master list of actors (all actor_id that appear in actor_films)
WITH
actor_master AS (
  SELECT DISTINCT actor_id, actor
  FROM actor_films
),

-- 2) all the years we want to process
years AS (
  SELECT generate_series(1970, 2021) AS year
),

-- 3) all actor x year combinations
actor_years AS (
  SELECT m.actor_id, m.actor, y.year AS current_year
  FROM actor_master m
  CROSS JOIN years y
)

INSERT INTO actors (
  actor_id,
  actor,
  current_year,
  films,
  quality_class,
  years_since_last_film,
  is_active
)
SELECT
  ay.actor_id,
  ay.actor,
  ay.current_year,

-- 4) films accumulated up to current_year (ordered by year, film)
COALESCE(af_cum.films, '{}'::film_info[]) AS films,
-- 5) quality_class calculated over the cumulative average (af_cum.avg_rating)
CASE
    WHEN af_cum.avg_rating > 8 THEN 'star'
    WHEN af_cum.avg_rating > 7 THEN 'good'
    WHEN af_cum.avg_rating > 6 THEN 'average'
    ELSE 'bad'
  END AS quality_class,
-- 6) years_since_last_film: if there is a film this year -> 0, otherwise -> prev + 1 (if prev is NULL -> NULL)
CASE
    WHEN af_cum.has_film_this_year THEN 0
    WHEN af_cum.last_film_year IS NOT NULL THEN ay.current_year - af_cum.last_film_year
    ELSE NULL
  END AS years_since_last_film,
-- 7) is_active: true if there is a film in this year (af_cum.has_film_this_year)
af_cum.has_film_this_year AS is_active
FROM actor_years ay

-- LATERAL: cumulative aggregations per actor up to ay.current_year
LEFT JOIN LATERAL (
  SELECT
    array_agg(ROW(af.film, af.votes, af.rating, af.film_id, af.year)::film_info
              ORDER BY af.year, af.film) AS films,
    ROUND(AVG(af.rating)::numeric, 2) AS avg_rating,
    BOOL_OR(af.year = ay.current_year) AS has_film_this_year,
	MAX(af.year) FILTER (WHERE af.year <= ay.current_year) AS last_film_year -- Insert para calcular last_film_year
  FROM actor_films af
  WHERE af.actor_id = ay.actor_id
    AND af.year <= ay.current_year
) af_cum ON true

-- previous state: row for the actor in the previous year (ay.current_year - 1)
LEFT JOIN actors a_prev
  ON a_prev.actor_id = ay.actor_id
 AND a_prev.current_year = ay.current_year - 1

-- IMPORTANT: we only insert rows where af_cum has at least 1 film_info
WHERE af_cum.films IS NOT NULL
  AND array_length(af_cum.films, 1) > 0

-- Upsert: insert new rows; if exists update selected columns
ON CONFLICT (actor_id, current_year) DO UPDATE
SET
  actor = EXCLUDED.actor,
  films = EXCLUDED.films,
  quality_class = EXCLUDED.quality_class,
  years_since_last_film = EXCLUDED.years_since_last_film,
  is_active = EXCLUDED.is_active
WHERE actors.actor IS DISTINCT FROM EXCLUDED.actor
   OR actors.films IS DISTINCT FROM EXCLUDED.films
   OR actors.quality_class IS DISTINCT FROM EXCLUDED.quality_class
   OR actors.years_since_last_film IS DISTINCT FROM EXCLUDED.years_since_last_film
   OR actors.is_active IS DISTINCT FROM EXCLUDED.is_active;