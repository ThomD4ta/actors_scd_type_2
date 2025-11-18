-- Step 1. Create TYPE to keep the ARRAY structure 
-- Struct film_info for actors table
CREATE TYPE film_info AS (
	film TEXT,
	votes INTEGER,
	rating REAL,
	film_id TEXT,
	year INTEGER
)


-- Step 2. Create actors table, including actor_id
CREATE TABLE actors (
	actor_id TEXT,
	actor TEXT,
	current_year INTEGER,
	films film_info[],
	quality_class TEXT,
	years_since_last_film INTEGER,
	is_active BOOLEAN,
	PRIMARY KEY (actor_id, current_year)
)

-- Step 3. Create a SCD table actors_history_scd 
-- Add an SCD for quality_class based on the films each actor participates in

CREATE TABLE actors_history_scd (
	actor TEXT,
	actor_id TEXT,
	slot_start INTEGER,
	slot_end INTEGER,
	quality_class quality_class,
	is_active BOOLEAN,
	current_year INTEGER,
	PRIMARY KEY (actor_id, slot_start)
	);


-- Step 4. Historic Snapshot: Create scd_type to ensure consistency across all CTEs for Historic Snapshot

CREATE TYPE actors_scd_type AS (
                    quality_class quality_class,
                    is_active boolean,
                    slot_start INTEGER,
                    slot_end INTEGER