{{ config(
    materialized = 'table',
    schema = 'tourenplanung'
) }}

WITH basis AS (

    SELECT
        *,

        -- Umsatz und Rohertrag
        GREATEST(
            COALESCE(umsatz_dieses_jahr, 0), 0
        ) AS umsatz_score_basis,

        GREATEST(
            COALESCE(rohertrag_dieses_jahr, 0), 0
        ) AS rohertrag_score_basis,

        -- Relative negative Umsatzentwicklung (0 bis 1)
        CASE
            WHEN umsatz_vorjahr_ytd > 0
             AND umsatzentwicklung_prozent < 0
            THEN LEAST(
                1,
                ABS(umsatzentwicklung_prozent) / 100.0
            )
            ELSE 0
        END AS entwicklung_score_basis,

        -- Absoluter Umsatzverlust in Euro (YTD)
        CASE
            WHEN umsatz_vorjahr_ytd > 0
            THEN GREATEST(
                0,
                umsatz_vorjahr_ytd
                    - COALESCE(umsatz_dieses_jahr, 0)
            )
            ELSE 0
        END AS umsatzverlust_absolut,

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

        -- ABC-Bewertung
        CASE UPPER(TRIM(COALESCE(adr_abc_kunde, '')))
            WHEN 'A' THEN 1.0
            WHEN 'B' THEN 0.8
            WHEN 'C' THEN 0.6
            WHEN 'D' THEN 0.3
            WHEN 'E' THEN 0.1
            ELSE 0.0
        END AS abc_score_basis,

        -- Pflichtkategorien: nur bewertbare Bestandskunden
        CASE
            WHEN pflichtkategorien_kundenstatus = 'Bestandskunde'
             AND COALESCE(
                 anzahl_pflichtkategorien_bewertbar, 0
             ) > 0
             AND pflichtkategorien_lueckenquote IS NOT NULL
            THEN GREATEST(
                0,
                LEAST(1, pflichtkategorien_lueckenquote)
            )
            ELSE NULL::numeric
        END AS pflichtkategorien_score_basis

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
            AS max_rohertrag,

        MAX(umsatzverlust_absolut)
            OVER (PARTITION BY vertreter_key)
            AS max_umsatzverlust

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

        -- Umsatzentwicklung: 70 % Euroverlust,
        -- 30 % relativer Umsatzrueckgang
        (
            0.70 * COALESCE(
                umsatzverlust_absolut::numeric
                / NULLIF(max_umsatzverlust, 0),
                0
            )
            + 0.30 * entwicklung_score_basis
        ) AS score_entwicklung,

        besuch_score_basis AS score_besuch,

        letzter_besuch_score_basis
            AS score_letzter_besuch,

        abc_score_basis AS score_abc,

        pflichtkategorien_score_basis
            AS score_pflichtkategorien,

        CASE
            WHEN pflichtkategorien_score_basis IS NOT NULL
                THEN 1
            ELSE 0
        END AS ist_pflichtkategorien_scoring

    FROM normalisierung

),

ergebnis AS (

    SELECT
        *,

        -- Unmittelbar vorheriges Scoring zum Vergleich:
        -- alte relative Entwicklung, alte Gewichte,
        -- alte Normierung bei fehlenden Pflichtkategorien.
        ROUND((
            (
                0.10 * score_umsatz
                + 0.20 * entwicklung_score_basis
                + 0.15 * score_besuch
                + 0.15 * score_letzter_besuch
                + 0.15 * score_abc
                + 0.25 * COALESCE(score_pflichtkategorien, 0)
            )
            /
            CASE
                WHEN ist_pflichtkategorien_scoring = 1
                    THEN 1.00
                ELSE 0.75
            END
        )::numeric, 4) AS score_gesamt_bisher,

        -- Neues Scoring (100 %)
        -- 30 % Umsatzentwicklung
        -- 25 % Umsatz
        -- 20 % ABC
        -- 15 % Pflichtkategorien
        --  5 % Besuchsdefizit
        --  5 % letzter Besuch
        ROUND((
              0.30 * COALESCE(score_entwicklung, 0)
            + 0.25 * COALESCE(score_umsatz, 0)
            + 0.20 * COALESCE(score_abc, 0)
            + 0.15 * COALESCE(score_pflichtkategorien, 0)
            + 0.05 * COALESCE(score_besuch, 0)
            + 0.05 * COALESCE(score_letzter_besuch, 0)
        )::numeric, 4) AS score_gesamt

    FROM teil_scores

)

SELECT
    *,

    ROUND(
        score_gesamt - score_gesamt_bisher, 4
    ) AS score_veraenderung,

    ROW_NUMBER() OVER (
        PARTITION BY vertreter_key
        ORDER BY
            score_gesamt DESC,
            beleg_adress_key
    ) AS prioritaet_rang

FROM ergebnis