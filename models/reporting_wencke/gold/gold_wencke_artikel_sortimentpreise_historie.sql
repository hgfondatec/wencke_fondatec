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

)

SELECT
    *,

    preis_status = 'Gültig'
        AS ist_heute_gueltig,

    preis_status = 'Abgelaufen'
        AS ist_abgelaufen,

    preis_status = 'Zukünftig'
        AS ist_zukuenftig

FROM sortimentpreise