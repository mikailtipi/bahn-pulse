-- Day spine for the MetricFlow semantic layer (configured in _semantic_models.yml).
SELECT d AS date_day
FROM UNNEST(sequence(DATE '2025-01-01', DATE '2027-12-31', INTERVAL '1' DAY)) AS t (d)
