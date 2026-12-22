{{ config(
    materialized = 'table',
    schema = 'tourenplanung'
) }}

WITH kunden AS (

    SELECT DISTINCT
        beleg_adress_key,
        adr_nr,
        adr_text,
        vertreter_key,
        adr_adressgruppe_key,
        adr_adressgruppe_name

    FROM {{ ref('gold_wencke_adressen') }}

    WHERE vertreter_key IN (
        '103_36',
        '111_36',
        '114_36',
        '115_36',
        '301_32',
        '307_32',
        '367_32',
        '767_32',
        '201_42',
        '206_42',
        '207_42',
        '209_42'
    )

),

-- ==================================================
-- PFLICHTKATEGORIEN JE ADRESSGRUPPE
-- ==================================================

pflichtkategorien AS (

    SELECT DISTINCT

        TRIM(adressart_key::text)
            AS adressart_key,

        TRIM(hauptwarengruppe_id::text)
            AS hauptwarengruppe_id

    FROM {{ source('reporting', 'raw_wencke_pflichtkategorien') }} 

    WHERE NULLIF(TRIM(adressart_key::text), '') IS NOT NULL

      AND NULLIF(
          TRIM(hauptwarengruppe_id::text),
          ''
      ) IS NOT NULL

),

-- ==================================================
-- ZENTRALER ARTIKELSTAMM
-- ==================================================

artikel AS (

    SELECT
        art_artikelnummer,

        NULLIF(
            TRIM(art_hauptkategorie_nummer::text),
            ''
        ) AS hauptwarengruppe_id,

        art_hauptkategorie_name,
        art_hauptkategorie_bezeichnung

    FROM {{ ref('gold_wencke_artikel_attribute') }}

),

-- ==================================================
-- EINDEUTIGE HAUPTWARENGRUPPEN
-- ==================================================

hauptwarengruppen AS (

    SELECT
        hauptwarengruppe_id,

        MAX(
            NULLIF(TRIM(art_hauptkategorie_name), '')
        ) AS hauptwarengruppe_name,

        MAX(
            NULLIF(TRIM(art_hauptkategorie_bezeichnung), '')
        ) AS hauptwarengruppe_bezeichnung

    FROM artikel

    WHERE hauptwarengruppe_id IS NOT NULL

    GROUP BY hauptwarengruppe_id

),

-- ==================================================
-- UMSATZ JE KUNDE UND HAUPTWARENGRUPPE
-- ==================================================

umsatz_kategorien AS (

    SELECT
        f.adress_key,

        a.hauptwarengruppe_id,

        -- Rollierende letzte 12 Monate
        COALESCE(
            SUM(f.rechnung_umsatz_vor_bonus_calc)
                FILTER (

                    WHERE f.bel_date >=
                        CURRENT_DATE + INTERVAL '1 day'
                        - INTERVAL '12 months'

                ),
            0
        ) AS umsatz_12m,

        -- Historische positive Umsätze
        BOOL_OR(
            COALESCE(
                f.rechnung_umsatz_vor_bonus_calc,
                0
            ) > 0
        ) AS hat_positiven_umsatz_historisch,

        -- Positive Umsätze der letzten 12 Monate
        COUNT(*) FILTER (

            WHERE f.bel_date >=
                CURRENT_DATE + INTERVAL '1 day'
                - INTERVAL '12 months'

              AND f.rechnung_umsatz_vor_bonus_calc > 0

        ) AS positive_umsatzpositionen_12m

    FROM {{ ref('gold_wencke_facts_belege_positionen') }} f

    LEFT JOIN artikel a
        ON f.pos_artikel_nr = a.art_artikelnummer

    WHERE f.adress_key IN (

        SELECT beleg_adress_key
        FROM kunden

    )

      AND f.bel_date < CURRENT_DATE + INTERVAL '1 day'

    GROUP BY
        f.adress_key,
        a.hauptwarengruppe_id

),

-- ==================================================
-- GESAMTER KUNDENUMSATZ UND KUNDENSTATUS
-- ==================================================

kunden_umsatzstatus AS (

    SELECT
        adress_key,

        SUM(umsatz_12m)
            AS kundenumsatz_12m,

        BOOL_OR(hat_positiven_umsatz_historisch)
            AS hat_positiven_umsatz_historisch,

        COALESCE(
            SUM(positive_umsatzpositionen_12m)
                FILTER (
                    WHERE hauptwarengruppe_id IS NULL
                ),
            0
        ) AS nicht_zugeordnete_umsatzpositionen_12m

    FROM umsatz_kategorien

    GROUP BY adress_key

),

-- ==================================================
-- SOLL-SORTIMENT PRO KUNDE
-- ==================================================

kunden_pflichtkategorien AS (

    SELECT
        k.beleg_adress_key,
        k.adr_nr,
        k.adr_text,
        k.vertreter_key,
        k.adr_adressgruppe_key,
        k.adr_adressgruppe_name,

        p.hauptwarengruppe_id,

        COALESCE(
            h.hauptwarengruppe_name,
            h.hauptwarengruppe_bezeichnung,
            CONCAT(
                'Hauptwarengruppe ',
                p.hauptwarengruppe_id
            )
        ) AS hauptwarengruppe_name,

        h.hauptwarengruppe_bezeichnung,

        CASE
            WHEN h.hauptwarengruppe_id IS NOT NULL
                THEN 1
            ELSE 0
        END AS ist_kategorie_zugeordnet

    FROM kunden k

    INNER JOIN pflichtkategorien p

        ON TRIM(k.adr_adressgruppe_key::text)
            = p.adressart_key

    LEFT JOIN hauptwarengruppen h

        ON p.hauptwarengruppe_id
            = h.hauptwarengruppe_id

),

-- ==================================================
-- SOLL-IST-ABGLEICH
-- ==================================================

ergebnis AS (

    SELECT

        k.*,

        COALESCE(
            u.umsatz_12m,
            0
        ) AS umsatz_pflichtkategorie_12m,

        COALESCE(
            ku.kundenumsatz_12m,
            0
        ) AS kundenumsatz_12m,

        COALESCE(
            ku.hat_positiven_umsatz_historisch,
            FALSE
        ) AS hat_positiven_umsatz_historisch,

        COALESCE(
            ku.nicht_zugeordnete_umsatzpositionen_12m,
            0
        ) AS nicht_zugeordnete_umsatzpositionen_12m,

        1 AS ist_pflichtkategorie,

        CASE

            WHEN k.ist_kategorie_zugeordnet = 0
                THEN 'Nicht bewertbar'

            WHEN COALESCE(u.umsatz_12m, 0) > 0
                THEN 'Abgedeckt'

            WHEN COALESCE(
                ku.nicht_zugeordnete_umsatzpositionen_12m,
                0
            ) > 0
                THEN 'Nicht eindeutig bewertbar'

            ELSE 'Offen'

        END AS pflichtkategorie_status

    FROM kunden_pflichtkategorien k

    LEFT JOIN umsatz_kategorien u

        ON k.beleg_adress_key = u.adress_key

       AND k.hauptwarengruppe_id
            = u.hauptwarengruppe_id

    LEFT JOIN kunden_umsatzstatus ku

        ON k.beleg_adress_key = ku.adress_key

)

-- ==================================================
-- FINALES ERGEBNIS
-- ==================================================

SELECT

    *,

    CASE
        WHEN pflichtkategorie_status = 'Abgedeckt'
            THEN 1
        ELSE 0
    END AS ist_abgedeckt,

    CASE
        WHEN pflichtkategorie_status = 'Offen'
            THEN 1
        ELSE 0
    END AS ist_offen,

    CASE
        WHEN pflichtkategorie_status IN (
            'Abgedeckt',
            'Offen'
        )
            THEN 1
        ELSE 0
    END AS ist_bewertbar,

    CASE

        WHEN hat_positiven_umsatz_historisch = FALSE
            THEN 'Neukundenpotenzial'

        ELSE 'Bestandskunde'

    END AS kundenstatus,

    CURRENT_DATE AS berechnungsdatum

FROM ergebnis