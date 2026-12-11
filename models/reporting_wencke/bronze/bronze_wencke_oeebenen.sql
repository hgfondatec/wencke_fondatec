{{ config(
    materialized = 'table',
    schema = 'wencke'
) }}

SELECT
    oe_nr, 
    mandant, 
    oe_ebene, 
    oe_kurzbez,
    oe_bezeichnung 
FROM {{ source('raw', 'wencke_lv_oe_ebenen') }}