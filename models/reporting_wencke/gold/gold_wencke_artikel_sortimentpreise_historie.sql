{{ config(
    materialized = 'table',
    schema = 'wencke',
    tags = ['gold', 'sortimentpreise', 'historie']
) }}

WITH sortimentpreise AS (

    SELECT
        sp.*,

        -- Gültigkeitsstatus
        CASE
            WHEN gueltig_ab IS NULL
              OR gueltig_bis IS NULL
              OR gueltig_ab > gueltig_bis
                THEN 'Unbekannt'

            WHEN CURRENT_DATE BETWEEN gueltig_ab AND gueltig_bis
                THEN 'Gültig'

            WHEN gueltig_ab > CURRENT_DATE
                THEN 'Zukünftig'

            WHEN gueltig_bis < CURRENT_DATE
                THEN 'Abgelaufen'

            ELSE 'Unbekannt'
        END AS preis_status,

        -- Artikel oder Warengruppe
        CASE
            WHEN artikel IS NULL
                THEN 'Unbekannt'

            WHEN LENGTH(artikel::text) = 4
                THEN 'Warengruppe'

            ELSE 'Artikel'
        END AS artikel_preis_herkunft,

        -- Ursprüngliche Keys
        CONCAT(
            COALESCE(artikel::text, ''),
            '_',
            COALESCE(mandant::text, '')
        ) AS artikel_key,

        CONCAT(
            COALESCE(adr_nr::text, ''),
            '_',
            COALESCE(mandant::text, '')
        ) AS adress_key

    FROM {{ ref('bronze_wencke_artikel_sortimentpreise') }} sp

),

-- Eindeutige Preisstände je Gültigkeitsbeginn
preisstaende AS (

    SELECT
        mandant,
        adr_nr,
        artikel,
        gueltig_ab,

        CASE
            WHEN COUNT(DISTINCT kunde_vk) = 1
                THEN MAX(kunde_vk)
            ELSE NULL
        END AS kunde_vk

    FROM sortimentpreise

    WHERE gueltig_ab IS NOT NULL
      AND adr_nr IS NOT NULL
      AND artikel IS NOT NULL

    GROUP BY
        mandant,
        adr_nr,
        artikel,
        gueltig_ab

),

-- Vorherigen Preis ermitteln
preisentwicklung AS (

    SELECT
        *,

        LAG(kunde_vk) OVER preis_window
            AS vorheriger_kunde_vk,

        LAG(gueltig_ab) OVER preis_window
            AS vorheriger_gueltig_ab

    FROM preisstaende

    WINDOW preis_window AS (

        PARTITION BY
            mandant,
            adr_nr,
            artikel

        ORDER BY
            gueltig_ab ASC

    )

)

SELECT
    sp.*,

    -- Gültigkeitsflags
    sp.preis_status = 'Gültig'
        AS ist_heute_gueltig,

    sp.preis_status = 'Abgelaufen'
        AS ist_abgelaufen,

    sp.preis_status = 'Zukünftig'
        AS ist_zukuenftig,

    -- Historien-Key für Power BI
    CONCAT(
        sp.adress_key,
        '_',
        sp.artikel_key
    ) AS historie_key,

    -- Vorheriger Preisstand
    pe.vorheriger_kunde_vk,

    pe.vorheriger_gueltig_ab,

    -- Preisentwicklung absolut
    pe.kunde_vk::numeric
        - pe.vorheriger_kunde_vk::numeric
        AS preisentwicklung_absolut,

    -- Preisentwicklung prozentual
    (
        pe.kunde_vk::numeric
        - pe.vorheriger_kunde_vk::numeric
    )
    / NULLIF(pe.vorheriger_kunde_vk::numeric, 0)
        AS preisentwicklung_prozent

FROM sortimentpreise sp

LEFT JOIN preisentwicklung pe
    ON sp.mandant = pe.mandant
   AND sp.adr_nr = pe.adr_nr
   AND sp.artikel = pe.artikel
   AND sp.gueltig_ab = pe.gueltig_ab