{{ config(
    materialized = 'table',
    schema = 'wencke'
) }}

SELECT

    mandant,
    wencke_id, 
    adr_wencke_id, 
    anp_name, 
    anp_vorname,
    anp_nachname, 
    anp_position, 
    anp_abteilung, 
    anp_telefon, 
    anp_mobiltelefon, 
    anp_email, 
    anp_strasse, 
    anp_hausnummer, 
    anp_plz, 
    anp_ort, 
    anp_land

FROM {{ source('raw', 'wencke_lv_ansprechpartner') }}