{{
    config(
        materialized = 'table',
        schema = 'wencke'
    )
}}

WITH lvv AS (

    SELECT 

    wencke_id,
    adr_wencke_id ,
    mandant,
	lfa_name_1,
    lfa_name_2,
	lfa_strasse,
	lfa_ort,
	lfa_plz,
	lfa_land

    FROM {{ ref('bronze_wencke_lieferadressen') }} 

)

SELECT

    *

FROM lvv 