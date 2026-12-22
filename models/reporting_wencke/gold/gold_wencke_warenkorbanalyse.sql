{{
    config(
        materialized = 'table',
        schema = 'wencke'
    )
}}

{% set min_gemeinsame_warenkoerbe = var(
    'warenkorb_min_gemeinsam', 10
) %}

-- Jeder Artikel einmal je Warenkorb
WITH warenkorb AS (

    SELECT DISTINCT
        mandant,
        wencke_id AS warenkorb_key,
        pos_artikel_nr AS artikelnummer

    FROM {{ ref('gold_wencke_facts_belege_positionen') }}

    WHERE bel_date >= CURRENT_DATE - INTERVAL '12 months'
        AND bel_date < CURRENT_DATE + INTERVAL '1 day'
        AND bel_art = 'R'
        AND rechnung_menge_calc > 0
        AND wencke_id IS NOT NULL
        AND mandant IS NOT NULL
        AND NULLIF(TRIM(pos_artikel_nr::text), '') IS NOT NULL

        -- Ausschluss Nebenkosten und Sonderartikel
        AND TRIM(pos_artikel_nr::text) NOT IN (

            -- Allgemeine Nebenkostenartikel
            '09990002',
            '09990017',
            '09990013',
            '09990016',
            '09990018',
            '09990317',

            -- Fracht-, Porto- und Versandkosten
            '!!!TMP735!!!',
            '07360143',
            '07360360',
            '09020043',
            '09100809',
            '09601771',
            '09609998',
            '09710980',
            '09710999',
            '0990204',
            '09990010',
            '09990023',
            '09990024',
            '09990086',
            '09990202',
            '09990205',
            '09990206',
            '09990208',
            '09990209',
            '09990296',
            '09990316',
            '99039',
            '99991000',
            'TMP054',
            

            -- Weitere ausgeschlossene Artikel
            '29230006',
            '29230012',
            '29230013',
            '29230014',
            '29230023',
            '29230029',
            '29230030',
            '29230034',
            '29230035',
            '29230040',
            '29230041',
            '29230043',
            '29230044',
            '29230058',
            '29230059',
            '29230061',
            '29230062',
            '29230067',
            '29230078',
            '29230082',
            '29230083',
            '29230085',
            '29230086',
            '29230089',
            '29230093',
            '29230100',
            '29230102',
            '29230103',
            '29230104',
            '29230108',
            '33330104'

        )

),

-- Anzahl aller Warenkörbe je Mandant
warenkorb_gesamt AS (

    SELECT
        mandant,
        COUNT(DISTINCT warenkorb_key) AS anzahl_warenkoerbe

    FROM warenkorb

    GROUP BY mandant

),

-- Anzahl der Warenkörbe je Artikel und Mandant
artikel_haeufigkeit AS (

    SELECT
        mandant,
        artikelnummer,
        COUNT(*) AS anzahl_warenkoerbe

    FROM warenkorb

    GROUP BY
        mandant,
        artikelnummer

),

-- Ausschluss von Artikeln unterhalb der Mindesthäufigkeit
warenkorb_relevant AS (

    SELECT
        w.mandant,
        w.warenkorb_key,
        w.artikelnummer

    FROM warenkorb w

    INNER JOIN artikel_haeufigkeit a
        ON w.mandant = a.mandant
        AND w.artikelnummer = a.artikelnummer

    WHERE a.anzahl_warenkoerbe >= {{ min_gemeinsame_warenkoerbe }}

),

-- Gemeinsam gekaufte Artikel
artikel_kombinationen AS (

    SELECT
        a.mandant,
        a.artikelnummer AS artikelnummer_a,
        b.artikelnummer AS artikelnummer_b,

        COUNT(*) AS gemeinsame_warenkoerbe

    FROM warenkorb_relevant a

    INNER JOIN warenkorb_relevant b
        ON a.mandant = b.mandant
        AND a.warenkorb_key = b.warenkorb_key
        AND a.artikelnummer < b.artikelnummer

    GROUP BY
        a.mandant,
        a.artikelnummer,
        b.artikelnummer

    HAVING COUNT(*) >= {{ min_gemeinsame_warenkoerbe }}

),

-- Artikelkombinationen in beide Richtungen
kombinationen_bidirektional AS (

    SELECT
        mandant,
        artikelnummer_a,
        artikelnummer_b,
        gemeinsame_warenkoerbe

    FROM artikel_kombinationen

    UNION ALL

    SELECT
        mandant,
        artikelnummer_b AS artikelnummer_a,
        artikelnummer_a AS artikelnummer_b,
        gemeinsame_warenkoerbe

    FROM artikel_kombinationen

),

-- Artikelstammdaten inklusive Warengruppe
artikelstamm AS (

    SELECT
        art_artikelnummer AS artikelnummer,

        MAX(art_artikelname) AS artikelname,

        CASE
            WHEN COUNT(
                DISTINCT NULLIF(
                    TRIM(art_warengruppe::text), ''
                )
            ) = 1

                THEN MAX(
                    NULLIF(TRIM(art_warengruppe::text), '')
                )

            ELSE NULL

        END AS warengruppe

    FROM {{ ref('gold_wencke_artikel_attribute') }}

    GROUP BY
        art_artikelnummer

),

-- Berechnung der Warenkorbkennzahlen
kennzahlen AS (

    SELECT
        k.mandant,

        -- Ausgangsartikel
        k.artikelnummer_a,
        art_a.artikelname AS artikelname_a,
        CONCAT_WS(
            ' - ',
            k.artikelnummer_a::text,
            NULLIF(TRIM(art_a.artikelname::text), '')
        ) AS artikelbezeichnung_a,
        art_a.warengruppe AS warengruppe_a,

        -- Zusatzartikel
        k.artikelnummer_b,
        art_b.artikelname AS artikelname_b,
        CONCAT_WS(
            ' - ',
            k.artikelnummer_b::text,
            NULLIF(TRIM(art_b.artikelname::text), '')
        ) AS artikelbezeichnung_b,
        art_b.warengruppe AS warengruppe_b,

        -- Warengruppenvergleich
        CASE
            WHEN art_a.warengruppe IS NULL
                OR art_b.warengruppe IS NULL

                THEN 'Nicht eindeutig zugeordnet'

            WHEN art_a.warengruppe = art_b.warengruppe

                THEN 'Gleiche Warengruppe'

            ELSE 'Unterschiedliche Warengruppen'

        END AS warengruppenvergleich,

        -- Anzahl Warenkörbe
        g.anzahl_warenkoerbe AS warenkoerbe_gesamt,

        a.anzahl_warenkoerbe AS warenkoerbe_artikel_a,

        b.anzahl_warenkoerbe AS warenkoerbe_artikel_b,

        k.gemeinsame_warenkoerbe,

        -- Rechnungsanteil Artikel A je Mandant
        100.0 * a.anzahl_warenkoerbe
            / NULLIF(g.anzahl_warenkoerbe, 0)
            AS kaufquote_artikel_a_prozent,

        -- Rechnungsanteil Artikel B je Mandant
        100.0 * b.anzahl_warenkoerbe
            / NULLIF(g.anzahl_warenkoerbe, 0)
            AS kaufquote_artikel_b_prozent,

        -- Mitkaufrate / Confidence
        100.0 * k.gemeinsame_warenkoerbe
            / NULLIF(a.anzahl_warenkoerbe, 0)
            AS confidence_prozent,

        -- Kaufzusammenhang / Lift
        k.gemeinsame_warenkoerbe::numeric
            * g.anzahl_warenkoerbe
            / NULLIF(
                a.anzahl_warenkoerbe::numeric
                * b.anzahl_warenkoerbe,
                0
            )
            AS lift

    FROM kombinationen_bidirektional k

    INNER JOIN artikel_haeufigkeit a
        ON k.mandant = a.mandant
        AND k.artikelnummer_a = a.artikelnummer

    INNER JOIN artikel_haeufigkeit b
        ON k.mandant = b.mandant
        AND k.artikelnummer_b = b.artikelnummer

    INNER JOIN warenkorb_gesamt g
        ON k.mandant = g.mandant

    LEFT JOIN artikelstamm art_a
        ON k.artikelnummer_a = art_a.artikelnummer

    LEFT JOIN artikelstamm art_b
        ON k.artikelnummer_b = art_b.artikelnummer

),

-- Gesamtbewertung der Artikelkombination
bewertung AS (

    SELECT
        *,

        CASE
            WHEN lift <= 1
                THEN 'Kein positiver Kaufzusammenhang'

            WHEN gemeinsame_warenkoerbe < 20
                THEN 'Geringe Datenbasis'

            WHEN confidence_prozent < 10
                THEN 'Geringe Mitkaufrate'

            WHEN gemeinsame_warenkoerbe >= 50
                AND confidence_prozent >= 20
                AND lift >= 1.5
                THEN 'Hohe Mitkaufrelevanz'

            ELSE 'Prüfenswert'

        END AS warenkorb_bewertung

    FROM kennzahlen

)

SELECT
    mandant,

    -- ==================================================
    -- ARTIKELDATEN
    -- ==================================================

    artikelnummer_a,
    artikelname_a,
    artikelbezeichnung_a,
    warengruppe_a,

    artikelnummer_b,
    artikelname_b,
    artikelbezeichnung_b,
    warengruppe_b,

    warengruppenvergleich,

    -- Eindeutiger Kombinationsschlüssel je Mandant
    CONCAT_WS(
        '|',
        mandant,
        LEAST(artikelnummer_a, artikelnummer_b),
        GREATEST(artikelnummer_a, artikelnummer_b)
    ) AS artikelkombination_key,

    -- Einheitliche Artikelkombination inkl. Artikelnummern und Namen
    CASE
        WHEN artikelnummer_a < artikelnummer_b
            THEN CONCAT(artikelbezeichnung_a, ' + ', artikelbezeichnung_b)
        ELSE CONCAT(artikelbezeichnung_b, ' + ', artikelbezeichnung_a)
    END AS artikelkombination,

    -- ==================================================
    -- WARENKORBKENNZAHLEN
    -- ==================================================

    warenkoerbe_gesamt,
    warenkoerbe_artikel_a,
    warenkoerbe_artikel_b,
    gemeinsame_warenkoerbe,

    -- Rechnungsanteil Artikel A
    ROUND(
        kaufquote_artikel_a_prozent, 4
    ) AS kaufquote_artikel_a_prozent,

    -- Rechnungsanteil Artikel B
    ROUND(
        kaufquote_artikel_b_prozent, 4
    ) AS kaufquote_artikel_b_prozent,

    -- Mitkaufrate
    ROUND(
        confidence_prozent, 2
    ) AS confidence_prozent,

    -- Kaufzusammenhang
    ROUND(
        lift, 4
    ) AS lift,

    -- ==================================================
    -- BEWERTUNG
    -- ==================================================

    warenkorb_bewertung,

    CASE

        WHEN warenkorb_bewertung = 'Hohe Mitkaufrelevanz'

            THEN 'Alle Kriterien für hohe Mitkaufrelevanz erfüllt'

        WHEN warenkorb_bewertung = 'Kein positiver Kaufzusammenhang'

            THEN 'Artikel werden nicht überdurchschnittlich häufig gemeinsam gekauft'

        WHEN warenkorb_bewertung = 'Geringe Datenbasis'

            THEN CONCAT(
                'Nur ',
                gemeinsame_warenkoerbe,
                ' gemeinsame Rechnungen'
            )

        WHEN warenkorb_bewertung = 'Geringe Mitkaufrate'

            THEN CONCAT(
                'Mitkaufrate beträgt nur ',
                REPLACE(
                    ROUND(confidence_prozent, 2)::text,
                    '.',
                    ','
                ),
                ' %'
            )

        ELSE CONCAT_WS(
            ' | ',

            CASE
                WHEN gemeinsame_warenkoerbe < 50
                    THEN CONCAT(
                        'Nur ',
                        gemeinsame_warenkoerbe,
                        ' gemeinsame Rechnungen (Mindestwert für hohe Relevanz: 50)'
                    )
            END,

            CASE
                WHEN confidence_prozent < 20
                    THEN 'Mitkaufrate unter 20 %'
            END,

            CASE
                WHEN lift < 1.5
                    THEN 'Kaufzusammenhang unter Faktor 1,5'
            END

        )

    END AS bewertungsgrund,

    CURRENT_DATE AS berechnungsdatum

FROM bewertung
