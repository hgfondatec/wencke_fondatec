{{ config(
    materialized = 'table',
    schema = 'tourenplanung'
) }}

WITH kundendaten AS (

    SELECT
        beleg_adress_key,
        adr_nr,
        adr_text,
        adr_strasse,
        adr_plz,
        adr_ort,
        adr_land,
        vertreter_key,
        adr_abc_kunde,
        besuchsberichte_soll,
        besuch_ist,
        letzter_besuch,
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
-- UMSATZ UND ROHERTRAG
-- ==================================================

umsatz AS (

    SELECT
        adress_key,

        COALESCE(
            SUM(rechnung_umsatz_vor_bonus_calc) FILTER (

                WHERE bel_date >=
                    DATE_TRUNC('year', CURRENT_DATE)

                  AND bel_date <
                    CURRENT_DATE + INTERVAL '1 day'

            ),
            0
        ) AS umsatz_dieses_jahr,

        COALESCE(
            SUM(rechnung_umsatz_vor_bonus_calc) FILTER (

                WHERE bel_date >=
                    DATE_TRUNC('year', CURRENT_DATE)
                    - INTERVAL '1 year'

                  AND bel_date <
                    CURRENT_DATE
                    - INTERVAL '1 year'
                    + INTERVAL '1 day'

            ),
            0
        ) AS umsatz_vorjahr_ytd,

        COALESCE(
            SUM(rohertrag_vor_bonus_calc) FILTER (

                WHERE bel_date >=
                    DATE_TRUNC('year', CURRENT_DATE)

                  AND bel_date <
                    CURRENT_DATE + INTERVAL '1 day'

            ),
            0
        ) AS rohertrag_dieses_jahr

    FROM {{ ref('gold_wencke_facts_belege_positionen') }}

    WHERE adress_key IN (

        SELECT beleg_adress_key
        FROM kundendaten

    )

    GROUP BY adress_key

),

-- ==================================================
-- VERTRETER
-- ==================================================

vertreter AS (

    SELECT
        vertreter_key,

        MAX(ver_vertreternummer_name)
            AS ver_vertreternummer_name

    FROM {{ ref('gold_wencke_vertreter') }}

    GROUP BY vertreter_key

),

-- ==================================================
-- GEODATEN
-- ==================================================

geodaten AS (

    SELECT
        beleg_adress_key,
        latitude,
        longitude

    FROM reporting_tourenplanung.tourenplanung_geocoding

    WHERE geocoding_status = 'OK'

),

-- ==================================================
-- NEU: PFLICHTKATEGORIEN PRO KUNDE
-- ==================================================

pflichtkategorien AS (

    SELECT

        beleg_adress_key,
        vertreter_key,
        adr_adressgruppe_key,

        COUNT(*)::integer
            AS anzahl_pflichtkategorien,

        SUM(ist_abgedeckt)::integer
            AS anzahl_pflichtkategorien_abgedeckt,

        SUM(ist_offen)::integer
            AS anzahl_pflichtkategorien_offen,

        SUM(ist_bewertbar)::integer
            AS anzahl_pflichtkategorien_bewertbar,

        (
            COUNT(*) - SUM(ist_bewertbar)
        )::integer
            AS anzahl_pflichtkategorien_nicht_bewertbar,

        -- Prozentuale Sortimentsabdeckung

        ROUND(
            (
                100.0 * SUM(ist_abgedeckt)
                / NULLIF(SUM(ist_bewertbar), 0)
            )::numeric,
            2
        ) AS pflichtkategorien_abdeckung_prozent,

        -- Grundlage für späteres Scoring
        -- 0 = keine offenen Kategorien
        -- 1 = alle bewertbaren Kategorien offen

        ROUND(
            (
                SUM(ist_offen)::numeric
                / NULLIF(SUM(ist_bewertbar), 0)
            )::numeric,
            4
        ) AS pflichtkategorien_lueckenquote,

        -- Fehlende Warengruppen für Besuchsempfehlung

        STRING_AGG(
            hauptwarengruppe_name,
            ', ' ORDER BY
                hauptwarengruppe_name,
                hauptwarengruppe_id
        ) FILTER (

            WHERE ist_offen = 1

        ) AS pflichtkategorien_offen_text,

        CASE

            WHEN BOOL_OR(
                hat_positiven_umsatz_historisch
            )

                THEN 'Bestandskunde'

            ELSE 'Neukundenpotenzial'

        END AS pflichtkategorien_kundenstatus,

        MAX(berechnungsdatum)
            AS pflichtkategorien_berechnungsdatum

    FROM {{ ref('tourenplanung_pflichtkategorien_static') }}

    GROUP BY
        beleg_adress_key,
        vertreter_key,
        adr_adressgruppe_key

),

-- ==================================================
-- ZENTRALE KUNDENDATENBASIS
-- ==================================================

basis AS (

    SELECT

        -- Kundenstammdaten

        k.beleg_adress_key,
        k.adr_nr,
        k.adr_text,
        k.adr_strasse,
        k.adr_plz,
        k.adr_ort,
        k.adr_land,

        -- Vertreter

        k.vertreter_key,

        v.ver_vertreternummer_name
            AS vertreter,

        -- Kundenklassifizierung und Besuche

        k.adr_abc_kunde,
        k.besuchsberichte_soll,
        k.besuch_ist,
        k.letzter_besuch,

        -- Geodaten

        g.latitude,
        g.longitude,

        -- Wirtschaftliche Kennzahlen

        COALESCE(
            u.umsatz_dieses_jahr,
            0
        ) AS umsatz_dieses_jahr,

        COALESCE(
            u.umsatz_vorjahr_ytd,
            0
        ) AS umsatz_vorjahr_ytd,

        COALESCE(
            u.rohertrag_dieses_jahr,
            0
        ) AS rohertrag_dieses_jahr,

        -- Adressgruppe

        COALESCE(
            NULLIF(TRIM(k.adr_adressgruppe_name), ''),
            'Unbekannt'
        ) AS adr_adressgruppe_name,

        k.adr_adressgruppe_key,

        -- ==================================================
        -- NEU: PFLICHTKATEGORIEN
        -- ==================================================

        COALESCE(
            p.anzahl_pflichtkategorien,
            0
        ) AS anzahl_pflichtkategorien,

        COALESCE(
            p.anzahl_pflichtkategorien_abgedeckt,
            0
        ) AS anzahl_pflichtkategorien_abgedeckt,

        COALESCE(
            p.anzahl_pflichtkategorien_offen,
            0
        ) AS anzahl_pflichtkategorien_offen,

        COALESCE(
            p.anzahl_pflichtkategorien_bewertbar,
            0
        ) AS anzahl_pflichtkategorien_bewertbar,

        COALESCE(
            p.anzahl_pflichtkategorien_nicht_bewertbar,
            0
        ) AS anzahl_pflichtkategorien_nicht_bewertbar,

        p.pflichtkategorien_abdeckung_prozent,

        p.pflichtkategorien_lueckenquote,

        p.pflichtkategorien_offen_text,

        p.pflichtkategorien_kundenstatus,

        p.pflichtkategorien_berechnungsdatum,

        CASE

            WHEN p.anzahl_pflichtkategorien IS NULL

                THEN 'Keine Pflichtkategorien hinterlegt'

            WHEN p.anzahl_pflichtkategorien_bewertbar = 0

                THEN 'Nicht bewertbar'

            WHEN p.anzahl_pflichtkategorien_nicht_bewertbar > 0

                THEN 'Teilweise bewertbar'

            WHEN p.anzahl_pflichtkategorien_offen = 0

                THEN 'Vollständig abgedeckt'

            ELSE 'Offene Pflichtkategorien'

        END AS pflichtkategorien_status

    FROM kundendaten k

    LEFT JOIN umsatz u

        ON k.beleg_adress_key = u.adress_key

    LEFT JOIN vertreter v

        ON k.vertreter_key = v.vertreter_key

    LEFT JOIN geodaten g

        ON k.beleg_adress_key = g.beleg_adress_key

    LEFT JOIN pflichtkategorien p

        ON k.beleg_adress_key = p.beleg_adress_key

       AND k.vertreter_key = p.vertreter_key

       AND k.adr_adressgruppe_key = p.adr_adressgruppe_key

)

-- ==================================================
-- FINALES ERGEBNIS
-- ==================================================

SELECT

    *,

    ROUND(
        (
            100.0 * rohertrag_dieses_jahr
            / NULLIF(umsatz_dieses_jahr, 0)
        )::numeric,
        2
    ) AS rohertragsquote_prozent,

    ROUND(
        (
            100.0 * (
                umsatz_dieses_jahr - umsatz_vorjahr_ytd
            )
            / NULLIF(umsatz_vorjahr_ytd, 0)
        )::numeric,
        2
    ) AS umsatzentwicklung_prozent

FROM basis