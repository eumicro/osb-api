-- The customer catalog must offer both Domain Service and Keycloak.
-- keycloak-realm already has the Keycloak workflows; move it into the customer catalog.

UPDATE service_offerings
SET catalog_id = 'emergence-platformb',
    sort_order = 1
WHERE id = 'keycloak-realm'
  AND EXISTS (SELECT 1 FROM catalogs WHERE id = 'emergence-platformb');
