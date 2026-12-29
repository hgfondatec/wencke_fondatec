{{ config(
    materialized = 'table',
    schema = 'wencke'
) }}

SELECT
    wencke_id,
    adr_wencke_id,
    mandant,
	lfa_name_1,
    lfa_name_2,
	lfa_strasse,
	lfa_ort,
	lfa_plz,
	lfa_land
FROM {{ source('raw', 'wencke_lv_lieferadressen') }}