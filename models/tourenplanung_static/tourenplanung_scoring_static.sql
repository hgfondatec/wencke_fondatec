{{
    config(
        materialized = 'table',
        schema = 'tourenplanung'
    )
}}

WITH basis AS (

    SELECT
        *,

        -- Umsatz
        GREATEST(
            COALESCE(umsatz_dieses_jahr, 0),
            0
        ) AS umsatz_score_basis,

        -- Rohertrag
        GREATEST(
            COALESCE(rohertrag_dieses_jahr, 0),
            0
        ) AS rohertrag_score_basis,

        -- Negative Umsatzentwicklung
        CASE
            WHEN umsatz_vorjahr_ytd > 0
             AND umsatzentwicklung_prozent < 0
            THEN LEAST(
                1,
                ABS(umsatzentwicklung_prozent) / 100.0
            )
            ELSE 0
        END AS entwicklung_score_basis,

        -- Besuchsdefizit
        CASE
            WHEN COALESCE(besuchsberichte_soll, 0) <= 0
                THEN 0
            WHEN besuch_ist IS NULL
                THEN 0.5
            ELSE GREATEST(
                0,
                LEAST(
                    1,
                    1 - besuch_ist::numeric
                        / besuchsberichte_soll
                )
            )
        END AS besuch_score_basis,

        -- Letzter Besuch
        CASE
            WHEN letzter_besuch IS NULL
                THEN 0.5
            ELSE LEAST(
                1,
                GREATEST(
                    0,
                    CURRENT_DATE - letzter_besuch
                )::numeric / 365
            )
        END AS letzter_besuch_score_basis,

        -- Neue ABC-Bewertung
        CASE UPPER(TRIM(COALESCE(adr_abc_kunde, '')))
            WHEN 'A' THEN 1.0
            WHEN 'B' THEN 0.8
            WHEN 'C' THEN 0.6
            WHEN 'D' THEN 0.3
            WHEN 'E' THEN 0.1
            ELSE 0.0
        END AS abc_score_basis

    FROM {{ ref('tourenplanung_kunden') }}

),

normalisierung AS (

    SELECT
        *,

        MIN(umsatz_score_basis)
            OVER (PARTITION BY vertreter_key)
            AS min_umsatz,

        MAX(umsatz_score_basis)
            OVER (PARTITION BY vertreter_key)
            AS max_umsatz,

        MIN(rohertrag_score_basis)
            OVER (PARTITION BY vertreter_key)
            AS min_rohertrag,

        MAX(rohertrag_score_basis)
            OVER (PARTITION BY vertreter_key)
            AS max_rohertrag

    FROM basis

),

teil_scores AS (

    SELECT
        *,

        COALESCE(
            (umsatz_score_basis - min_umsatz)
            / NULLIF(max_umsatz - min_umsatz, 0),
            0
        ) AS score_umsatz,

        COALESCE(
            (rohertrag_score_basis - min_rohertrag)
            / NULLIF(max_rohertrag - min_rohertrag, 0),
            0
        ) AS score_rohertrag,

        entwicklung_score_basis AS score_entwicklung,

        besuch_score_basis AS score_besuch,

        letzter_besuch_score_basis
            AS score_letzter_besuch,

        abc_score_basis AS score_abc

    FROM normalisierung

),

ergebnis AS (

    SELECT
        *,

        -- Umsatz:                  15 %
        -- Rohertrag:                0 %
        -- Negative Entwicklung:    25 %
        -- Besuchsdefizit:          20 %
        -- Letzter Besuch:          20 %
        -- ABC-Klasse:              20 %

        ROUND((
            0.15 * score_umsatz
            + 0.25 * score_entwicklung
            + 0.20 * score_besuch
            + 0.20 * score_letzter_besuch
            + 0.20 * score_abc
        )::numeric, 4) AS score_gesamt

    FROM teil_scores

)

SELECT
    *,

    ROW_NUMBER() OVER (
        PARTITION BY vertreter_key
        ORDER BY
            score_gesamt DESC,
            beleg_adress_key
    ) AS prioritaet_rang

FROM ergebnis