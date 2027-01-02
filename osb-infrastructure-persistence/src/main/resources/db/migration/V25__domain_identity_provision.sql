-- New Domain Service images run Flyway. domain-bff must wait until domain-api
-- has migrated, otherwise Flyway baselines an incomplete schema.
-- The login cookie of a bound identity provider exceeds the default ingress header buffer.

UPDATE templates
SET content = replace(
    content,
    $old$    spec:
      containers:
        - name: domain-bff
$old$,
    $new$    spec:
      initContainers:
        - name: wait-domain-api
          image: curlimages/curl:8.11.1
          imagePullPolicy: IfNotPresent
          command: ["sh", "-c", "until curl -sf http://domain-api:8080/q/health/ready; do sleep 2; done"]
      containers:
        - name: domain-bff
$new$)
WHERE id = 'tpl-domain-stack'
  AND position('wait-domain-api' in content) = 0;

UPDATE templates
SET content = replace(
    content,
    $old$  name: domain-bff
  labels:
    app: domain-bff
    osb-instance-id: ${instanceId}
spec:
  ingressClassName: nginx
$old$,
    $new$  name: domain-bff
  labels:
    app: domain-bff
    osb-instance-id: ${instanceId}
  annotations:
    nginx.ingress.kubernetes.io/proxy-buffer-size: "16k"
    nginx.ingress.kubernetes.io/proxy-buffers-number: "8"
spec:
  ingressClassName: nginx
$new$)
WHERE id = 'tpl-domain-stack'
  AND position('proxy-buffer-size' in content) = 0;

UPDATE service_plans
SET schemas = replace(schemas::text, '"default": "0.1.3"', '"default": "0.1.7-identity"')::jsonb
WHERE id = 'domain-service-free'
  AND schemas::text LIKE '%"default": "0.1.3"%';
