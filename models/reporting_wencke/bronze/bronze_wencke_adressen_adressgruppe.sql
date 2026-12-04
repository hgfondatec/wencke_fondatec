{{ config(
    materialized = 'table',
    schema = 'wencke'
) }}

WITH adr_gruppe AS (

    SELECT DISTINCT
        art_id adrgruppe_id,
        adressart AS adrgruppe_name,
        mandant AS adrgruppe_mandant
    FROM {{ source('reporting', 'raw_wencke_adressart') }}

)

SELECT *
FROM adr_gruppe
WHERE adrgruppe_id IS NOT NULL