{{ config(
    materialized = 'table',
    schema = 'wencke'
) }}

SELECT
    wencke_id,
    mandant,
    bel_status,
    bel_nr,
    bel_steuer_art,
    bel_art,
    bel_beleg_gruppe,
    bel_adr_nr,
    bel_herkunft,
    bel_vertreter_nr,
    bel_versand_art,
    bel_liefer_versand_date,
    bel_nl_nachlieferung,
    bel_date,
    bel_project_nr,
    bel_oe_5,
    bel_oe_6,
    bel_oe_7,
    bel_oe_8,
    bel_beleg_bonus,
    bel_filiale,
    bel_liefernde_filiale,
    bel_lieferschein_nr,
    bel_created_by_user,
    bel_updated_by_user,
    bel_created_at,
    bel_ecom_id
FROM {{ source('raw', 'wencke_lv_belege') }}