-- Domain Service lifecycle: Keycloak realm osb-<instanceId>, OIDC client, and the
-- domain stack in namespace <instanceId>. Local Kind pods reach host Keycloak at
-- 172.19.0.1:18180. The UI address is http://domain-<instanceId>.localhost:8088/.

INSERT INTO templates (id, name, description, kind, content, enabled) VALUES
(
    'tpl-domain-realm-create',
    'Domain Service Create Realm',
    'Create Keycloak realm osb-<instanceId> for a Domain Service instance.',
    'HTTP_REQUEST',
    $tpl${"method":"POST","path":"/admin/realms","body":{"realm":"osb-${instanceId}","enabled":true,"displayName":"Domain ${instanceId}","attributes":{"osb.serviceId":"${serviceId}","osb.planId":"${planId}","osb.instanceId":"${instanceId}"}}}$tpl$,
    TRUE
),
(
    'tpl-domain-client-create',
    'Domain Service Create OIDC Client',
    'Create the Domain BFF client in realm osb-<instanceId>.',
    'HTTP_REQUEST',
    $tpl${"method":"POST","path":"/admin/realms/osb-${instanceId}/clients","body":{"clientId":"${parameters.oidc_client_id}","protocol":"openid-connect","publicClient":false,"secret":"domain-${instanceId}","redirectUris":["http://domain-${instanceId}.localhost:8088/*"],"webOrigins":["+"],"standardFlowEnabled":true,"directAccessGrantsEnabled":true}}$tpl$,
    TRUE
),
(
    'tpl-domain-realm-delete',
    'Domain Service Delete Realm',
    'Delete Keycloak realm osb-<instanceId>.',
    'HTTP_REQUEST',
    $tpl${"method":"DELETE","path":"/admin/realms/osb-${instanceId}"}$tpl$,
    TRUE
),
(
    'tpl-domain-realm-get',
    'Domain Service Get Realm',
    'Read Keycloak realm osb-<instanceId>.',
    'HTTP_REQUEST',
    $tpl${"method":"GET","path":"/admin/realms/osb-${instanceId}"}$tpl$,
    TRUE
),
(
    'tpl-domain-stack',
    'Domain Service Stack',
    'Postgres, OpenFGA, Elasticsearch, domain-api and domain-bff in namespace <instanceId>. UI http://domain-<instanceId>.localhost:8088/.',
    'KUBERNETES_RESOURCE',
    $tpl$
apiVersion: v1
kind: ConfigMap
metadata:
  name: postgres-init
  labels:
    osb-instance-id: ${instanceId}
data:
  init.sql: |
    CREATE DATABASE openfga;
---
apiVersion: v1
kind: Secret
metadata:
  name: domain-credentials
  labels:
    osb-instance-id: ${instanceId}
type: Opaque
stringData:
  POSTGRES_PASSWORD: domainservice
  QUARKUS_DATASOURCE_PASSWORD: domainservice
  DOMAIN_POSTGRES_PASSWORD: domainservice
  QUARKUS_KEYCLOAK_ADMIN_CLIENT_PASSWORD: admin
  QUARKUS_OIDC_CREDENTIALS_SECRET: domain-${instanceId}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: postgres
  labels:
    app: postgres
    osb-instance-id: ${instanceId}
spec:
  replicas: 1
  selector:
    matchLabels:
      app: postgres
      osb-instance-id: ${instanceId}
  template:
    metadata:
      labels:
        app: postgres
        osb-instance-id: ${instanceId}
    spec:
      containers:
        - name: postgres
          image: postgres:17-alpine
          imagePullPolicy: IfNotPresent
          ports:
            - containerPort: 5432
          env:
            - name: POSTGRES_USER
              value: domainservice
            - name: POSTGRES_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: domain-credentials
                  key: POSTGRES_PASSWORD
            - name: POSTGRES_DB
              value: domainservice
          volumeMounts:
            - name: init
              mountPath: /docker-entrypoint-initdb.d
          readinessProbe:
            exec:
              command: ["pg_isready", "-U", "domainservice", "-d", "domainservice"]
            initialDelaySeconds: 5
            periodSeconds: 5
          resources:
            requests:
              memory: 64Mi
              cpu: 20m
      volumes:
        - name: init
          configMap:
            name: postgres-init
---
apiVersion: v1
kind: Service
metadata:
  name: postgres
  labels:
    app: postgres
    osb-instance-id: ${instanceId}
spec:
  selector:
    app: postgres
    osb-instance-id: ${instanceId}
  ports:
    - port: 5432
      targetPort: 5432
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: openfga
  labels:
    app: openfga
    osb-instance-id: ${instanceId}
spec:
  replicas: 1
  selector:
    matchLabels:
      app: openfga
      osb-instance-id: ${instanceId}
  template:
    metadata:
      labels:
        app: openfga
        osb-instance-id: ${instanceId}
    spec:
      initContainers:
        - name: migrate
          image: openfga/openfga:v1.12.1
          imagePullPolicy: IfNotPresent
          args: ["migrate"]
          env:
            - name: OPENFGA_DATASTORE_ENGINE
              value: postgres
            - name: OPENFGA_DATASTORE_URI
              value: postgres://domainservice:domainservice@postgres:5432/openfga?sslmode=disable
      containers:
        - name: openfga
          image: openfga/openfga:v1.12.1
          imagePullPolicy: IfNotPresent
          args: ["run"]
          ports:
            - containerPort: 8080
          env:
            - name: OPENFGA_DATASTORE_ENGINE
              value: postgres
            - name: OPENFGA_DATASTORE_URI
              value: postgres://domainservice:domainservice@postgres:5432/openfga?sslmode=disable
            - name: OPENFGA_HTTP_ADDR
              value: 0.0.0.0:8080
          readinessProbe:
            httpGet:
              path: /healthz
              port: 8080
            initialDelaySeconds: 5
            periodSeconds: 5
          resources:
            requests:
              memory: 64Mi
              cpu: 20m
---
apiVersion: v1
kind: Service
metadata:
  name: openfga
  labels:
    app: openfga
    osb-instance-id: ${instanceId}
spec:
  selector:
    app: openfga
    osb-instance-id: ${instanceId}
  ports:
    - port: 8080
      targetPort: 8080
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: elasticsearch
  labels:
    app: elasticsearch
    osb-instance-id: ${instanceId}
spec:
  replicas: 1
  selector:
    matchLabels:
      app: elasticsearch
      osb-instance-id: ${instanceId}
  template:
    metadata:
      labels:
        app: elasticsearch
        osb-instance-id: ${instanceId}
    spec:
      containers:
        - name: elasticsearch
          image: docker.elastic.co/elasticsearch/elasticsearch:8.17.0
          imagePullPolicy: IfNotPresent
          ports:
            - containerPort: 9200
          env:
            - name: discovery.type
              value: single-node
            - name: xpack.security.enabled
              value: "false"
            - name: xpack.security.http.ssl.enabled
              value: "false"
            - name: ES_JAVA_OPTS
              value: -Xms512m -Xmx512m
          readinessProbe:
            httpGet:
              path: /_cluster/health
              port: 9200
            initialDelaySeconds: 10
            periodSeconds: 5
          resources:
            requests:
              memory: 768Mi
              cpu: 50m
            limits:
              memory: 1Gi
---
apiVersion: v1
kind: Service
metadata:
  name: elasticsearch
  labels:
    app: elasticsearch
    osb-instance-id: ${instanceId}
spec:
  selector:
    app: elasticsearch
    osb-instance-id: ${instanceId}
  ports:
    - port: 9200
      targetPort: 9200
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: openfga-model
  labels:
    osb-instance-id: ${instanceId}
data:
  model.json: |
    {
      "schema_version": "1.1",
      "conditions": {
        "attribute_equals": {
          "name": "attribute_equals",
          "expression": "attributes.contains('|' + attribute + '=' + expected + '|')",
          "parameters": {
            "attribute": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "expected": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "attributes": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            }
          }
        },
        "attribute_not_equals": {
          "name": "attribute_not_equals",
          "expression": "!attributes.contains('|' + attribute + '=' + expected + '|')",
          "parameters": {
            "attribute": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "expected": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "attributes": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            }
          }
        },
        "attribute_all": {
          "name": "attribute_all",
          "expression": "(a1 == '' || attributes.contains('|' + a1 + '=' + v1 + '|') == (op1 == 'EQ')) && (a2 == '' || attributes.contains('|' + a2 + '=' + v2 + '|') == (op2 == 'EQ')) && (a3 == '' || attributes.contains('|' + a3 + '=' + v3 + '|') == (op3 == 'EQ')) && (a4 == '' || attributes.contains('|' + a4 + '=' + v4 + '|') == (op4 == 'EQ')) && (a5 == '' || attributes.contains('|' + a5 + '=' + v5 + '|') == (op5 == 'EQ'))",
          "parameters": {
            "a1": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "op1": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "v1": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "a2": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "op2": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "v2": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "a3": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "op3": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "v3": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "a4": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "op4": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "v4": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "a5": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "op5": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "v5": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            },
            "attributes": {
              "type_name": "TYPE_NAME_STRING",
              "generic_types": []
            }
          }
        }
      },
      "type_definitions": [
        {
          "type": "user"
        },
        {
          "type": "group",
          "relations": {
            "member": {
              "this": {}
            }
          },
          "metadata": {
            "relations": {
              "member": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  }
                ]
              }
            }
          }
        },
        {
          "type": "context",
          "relations": {
            "owner": {
              "this": {}
            },
            "editor": {
              "this": {}
            },
            "viewer": {
              "this": {}
            },
            "discoverer": {
              "this": {}
            },
            "can_create": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  }
                ]
              }
            },
            "can_read": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "viewer"
                    }
                  }
                ]
              }
            },
            "can_update": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  }
                ]
              }
            },
            "can_delete": {
              "computedUserset": {
                "relation": "owner"
              }
            },
            "can_discover": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "discoverer"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "viewer"
                    }
                  }
                ]
              }
            }
          },
          "metadata": {
            "relations": {
              "owner": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "editor": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "viewer": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "discoverer": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  }
                ]
              },
              "can_create": {
                "directly_related_user_types": []
              },
              "can_read": {
                "directly_related_user_types": []
              },
              "can_update": {
                "directly_related_user_types": []
              },
              "can_delete": {
                "directly_related_user_types": []
              },
              "can_discover": {
                "directly_related_user_types": []
              }
            }
          }
        },
        {
          "type": "schema",
          "relations": {
            "parent": {
              "this": {}
            },
            "owner": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "owner"
                      }
                    }
                  }
                ]
              }
            },
            "editor": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "editor"
                      }
                    }
                  }
                ]
              }
            },
            "viewer": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "viewer"
                      }
                    }
                  }
                ]
              }
            },
            "discoverer": {
              "this": {}
            },
            "can_create": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  }
                ]
              }
            },
            "can_read": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "viewer"
                    }
                  }
                ]
              }
            },
            "can_update": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  }
                ]
              }
            },
            "can_delete": {
              "computedUserset": {
                "relation": "owner"
              }
            },
            "can_discover": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "discoverer"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "viewer"
                    }
                  }
                ]
              }
            }
          },
          "metadata": {
            "relations": {
              "parent": {
                "directly_related_user_types": [
                  {
                    "type": "context"
                  }
                ]
              },
              "owner": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "editor": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "viewer": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "discoverer": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  }
                ]
              },
              "can_create": {
                "directly_related_user_types": []
              },
              "can_read": {
                "directly_related_user_types": []
              },
              "can_update": {
                "directly_related_user_types": []
              },
              "can_delete": {
                "directly_related_user_types": []
              },
              "can_discover": {
                "directly_related_user_types": []
              }
            }
          }
        },
        {
          "type": "entity",
          "relations": {
            "parent": {
              "this": {}
            },
            "owner": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "owner"
                      }
                    }
                  }
                ]
              }
            },
            "editor": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "editor"
                      }
                    }
                  }
                ]
              }
            },
            "viewer": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "viewer"
                      }
                    }
                  }
                ]
              }
            },
            "can_create": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  }
                ]
              }
            },
            "can_read": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "viewer"
                    }
                  }
                ]
              }
            },
            "can_update": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  }
                ]
              }
            },
            "can_delete": {
              "computedUserset": {
                "relation": "owner"
              }
            }
          },
          "metadata": {
            "relations": {
              "parent": {
                "directly_related_user_types": [
                  {
                    "type": "schema"
                  }
                ]
              },
              "owner": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "editor": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "viewer": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "can_create": {
                "directly_related_user_types": []
              },
              "can_read": {
                "directly_related_user_types": []
              },
              "can_update": {
                "directly_related_user_types": []
              },
              "can_delete": {
                "directly_related_user_types": []
              }
            }
          }
        },
        {
          "type": "data_path",
          "relations": {
            "parent": {
              "this": {}
            },
            "owner": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "owner"
                      }
                    }
                  }
                ]
              }
            },
            "editor": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "editor"
                      }
                    }
                  }
                ]
              }
            },
            "viewer": {
              "union": {
                "child": [
                  {
                    "this": {}
                  },
                  {
                    "tupleToUserset": {
                      "tupleset": {
                        "relation": "parent"
                      },
                      "computedUserset": {
                        "relation": "viewer"
                      }
                    }
                  }
                ]
              }
            },
            "can_create": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  }
                ]
              }
            },
            "can_read": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "viewer"
                    }
                  }
                ]
              }
            },
            "can_update": {
              "union": {
                "child": [
                  {
                    "computedUserset": {
                      "relation": "owner"
                    }
                  },
                  {
                    "computedUserset": {
                      "relation": "editor"
                    }
                  }
                ]
              }
            },
            "can_delete": {
              "computedUserset": {
                "relation": "owner"
              }
            }
          },
          "metadata": {
            "relations": {
              "parent": {
                "directly_related_user_types": [
                  {
                    "type": "context"
                  },
                  {
                    "type": "schema"
                  },
                  {
                    "type": "entity"
                  },
                  {
                    "type": "data_path"
                  }
                ]
              },
              "owner": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "editor": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "viewer": {
                "directly_related_user_types": [
                  {
                    "type": "user"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "user",
                    "condition": "attribute_all"
                  },
                  {
                    "type": "group",
                    "relation": "member"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_not_equals"
                  },
                  {
                    "type": "group",
                    "relation": "member",
                    "condition": "attribute_all"
                  }
                ]
              },
              "can_create": {
                "directly_related_user_types": []
              },
              "can_read": {
                "directly_related_user_types": []
              },
              "can_update": {
                "directly_related_user_types": []
              },
              "can_delete": {
                "directly_related_user_types": []
              }
            }
          }
        }
      ]
    }
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: openfga-init
  labels:
    osb-instance-id: ${instanceId}
data:
  init.mjs: |
    #!/usr/bin/env node
    // Idempotent: ensure OpenFGA store + authorization model exist.
    import { readFileSync } from "node:fs";
    
    const OPENFGA_URL = process.env.OPENFGA_URL ?? "http://openfga:8080";
    const STORE_NAME = process.env.OPENFGA_STORE_NAME ?? "domain-service";
    const MODEL_FILE = process.env.OPENFGA_MODEL_FILE ?? "/model.json";
    
    async function waitForOpenFga() {
      console.log(`Waiting for OpenFGA at ${OPENFGA_URL}...`);
      for (let i = 0; i < 60; i++) {
        try {
          const response = await fetch(`${OPENFGA_URL}/healthz`);
          if (response.ok) return;
        } catch {
          // retry
        }
        await new Promise((resolve) => setTimeout(resolve, 2000));
      }
      throw new Error(`OpenFGA not healthy at ${OPENFGA_URL}`);
    }
    
    async function resolveStoreId() {
      const listed = await fetch(`${OPENFGA_URL}/stores`);
      if (!listed.ok) {
        throw new Error(`List stores failed: ${listed.status} ${await listed.text()}`);
      }
      const body = await listed.json();
      const existing = (body.stores ?? []).find((store) => store.name === STORE_NAME);
      if (existing?.id) return existing.id;
    
      console.log(`Creating store '${STORE_NAME}'...`);
      const created = await fetch(`${OPENFGA_URL}/stores`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ name: STORE_NAME }),
      });
      if (!created.ok) {
        throw new Error(`Create store failed: ${created.status} ${await created.text()}`);
      }
      const store = await created.json();
      if (!store.id) throw new Error("Create store response missing id");
      return store.id;
    }
    
    async function writeModel(storeId) {
      const model = JSON.parse(readFileSync(MODEL_FILE, "utf8"));
      console.log(`Writing authorization model to store ${storeId}...`);
      const response = await fetch(`${OPENFGA_URL}/stores/${storeId}/authorization-models`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(model),
      });
      if (!response.ok) {
        throw new Error(`Write model failed: ${response.status} ${await response.text()}`);
      }
    }
    
    await waitForOpenFga();
    const storeId = await resolveStoreId();
    console.log(`Store id: ${storeId}`);
    await writeModel(storeId);
    console.log(`OpenFGA init complete (store=${STORE_NAME}).`);
---
apiVersion: batch/v1
kind: Job
metadata:
  name: openfga-init
  labels:
    app: openfga-init
    osb-instance-id: ${instanceId}
spec:
  backoffLimit: 40
  template:
    metadata:
      labels:
        app: openfga-init
        osb-instance-id: ${instanceId}
    spec:
      restartPolicy: OnFailure
      containers:
        - name: init
          image: node:24-alpine
          imagePullPolicy: IfNotPresent
          command: ["node", "/init/init.mjs"]
          env:
            - name: OPENFGA_URL
              value: http://openfga:8080
            - name: OPENFGA_STORE_NAME
              value: domain-service
            - name: OPENFGA_MODEL_FILE
              value: /model/model.json
          volumeMounts:
            - name: model
              mountPath: /model
            - name: init
              mountPath: /init
      volumes:
        - name: model
          configMap:
            name: openfga-model
        - name: init
          configMap:
            name: openfga-init
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: domain-api
  labels:
    app: domain-api
    osb-instance-id: ${instanceId}
spec:
  replicas: 1
  selector:
    matchLabels:
      app: domain-api
      osb-instance-id: ${instanceId}
  template:
    metadata:
      labels:
        app: domain-api
        osb-instance-id: ${instanceId}
    spec:
      containers:
        - name: domain-api
          image: ghcr.io/eumicro/domain-service/domain-api:${parameters.image_tag}
          imagePullPolicy: IfNotPresent
          ports:
            - containerPort: 8080
          env:
            - name: QUARKUS_PROFILE
              value: compose
            - name: QUARKUS_DATASOURCE_JDBC_URL
              value: jdbc:postgresql://postgres:5432/domainservice
            - name: QUARKUS_DATASOURCE_USERNAME
              value: domainservice
            - name: QUARKUS_OIDC_AUTH_SERVER_URL
              value: http://172.19.0.1:18180/realms/osb-${instanceId}
            - name: QUARKUS_OIDC_TOKEN_ISSUER
              value: http://localhost:8180/realms/osb-${instanceId}
            - name: QUARKUS_OIDC_CLIENT_ID
              value: ${parameters.oidc_client_id}
            - name: QUARKUS_OIDC_DISCOVERY_ENABLED
              value: "false"
            - name: QUARKUS_OIDC_JWKS_PATH
              value: /protocol/openid-connect/certs
            - name: QUARKUS_OIDC_TOKEN_PATH
              value: /protocol/openid-connect/token
            - name: QUARKUS_KEYCLOAK_ADMIN_CLIENT_SERVER_URL
              value: http://172.19.0.1:18180
            - name: QUARKUS_KEYCLOAK_ADMIN_CLIENT_REALM
              value: master
            - name: QUARKUS_KEYCLOAK_ADMIN_CLIENT_CLIENT_ID
              value: admin-cli
            - name: QUARKUS_KEYCLOAK_ADMIN_CLIENT_USERNAME
              value: admin
            - name: QUARKUS_OPENFGA_URL
              value: http://openfga:8080
            - name: QUARKUS_OPENFGA_STORE
              value: domain-service
            - name: QUARKUS_ELASTICSEARCH_HOSTS
              value: elasticsearch:9200
          envFrom:
            - secretRef:
                name: domain-credentials
          readinessProbe:
            httpGet:
              path: /q/health/ready
              port: 8080
            initialDelaySeconds: 15
            periodSeconds: 5
          resources:
            requests:
              memory: 256Mi
              cpu: 50m
            limits:
              memory: 768Mi
---
apiVersion: v1
kind: Service
metadata:
  name: domain-api
  labels:
    app: domain-api
    osb-instance-id: ${instanceId}
spec:
  selector:
    app: domain-api
    osb-instance-id: ${instanceId}
  ports:
    - port: 8080
      targetPort: 8080
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: domain-bff
  labels:
    app: domain-bff
    osb-instance-id: ${instanceId}
spec:
  replicas: 1
  selector:
    matchLabels:
      app: domain-bff
      osb-instance-id: ${instanceId}
  template:
    metadata:
      labels:
        app: domain-bff
        osb-instance-id: ${instanceId}
    spec:
      containers:
        - name: domain-bff
          image: ghcr.io/eumicro/domain-service/domain-bff:${parameters.image_tag}
          imagePullPolicy: IfNotPresent
          ports:
            - containerPort: 8081
          env:
            - name: QUARKUS_PROFILE
              value: compose
            - name: DOMAIN_BFF_API_URL
              value: http://domain-api:8080
            - name: DOMAIN_BFF_UI_CONFIG_DIR
              value: /work/data/ui-config
            - name: DOMAIN_BFF_SHARED_UI_CONFIG_DIR
              value: /work/data/shared-ui-config
            - name: DOMAIN_POSTGRES_JDBC_URL
              value: jdbc:postgresql://postgres:5432/domainservice
            - name: DOMAIN_POSTGRES_USERNAME
              value: domainservice
            - name: QUARKUS_OIDC_AUTH_SERVER_URL
              value: http://172.19.0.1:18180/realms/osb-${instanceId}
            - name: QUARKUS_OIDC_TOKEN_ISSUER
              value: http://localhost:8180/realms/osb-${instanceId}
            - name: QUARKUS_OIDC_CLIENT_ID
              value: ${parameters.oidc_client_id}
            - name: QUARKUS_OIDC_DISCOVERY_ENABLED
              value: "false"
            - name: QUARKUS_OIDC_AUTHORIZATION_PATH
              value: http://localhost:8180/realms/osb-${instanceId}/protocol/openid-connect/auth
            - name: QUARKUS_OIDC_TOKEN_PATH
              value: /protocol/openid-connect/token
            - name: QUARKUS_OIDC_JWKS_PATH
              value: /protocol/openid-connect/certs
            - name: QUARKUS_OIDC_END_SESSION_PATH
              value: http://localhost:8180/realms/osb-${instanceId}/protocol/openid-connect/logout
          envFrom:
            - secretRef:
                name: domain-credentials
          volumeMounts:
            - name: ui-config
              mountPath: /work/data/ui-config
            - name: shared-ui-config
              mountPath: /work/data/shared-ui-config
          readinessProbe:
            httpGet:
              path: /q/health/ready
              port: 8081
            initialDelaySeconds: 15
            periodSeconds: 5
          resources:
            requests:
              memory: 256Mi
              cpu: 50m
            limits:
              memory: 768Mi
      volumes:
        - name: ui-config
          emptyDir: {}
        - name: shared-ui-config
          emptyDir: {}
---
apiVersion: v1
kind: Service
metadata:
  name: domain-bff
  labels:
    app: domain-bff
    osb-instance-id: ${instanceId}
spec:
  selector:
    app: domain-bff
    osb-instance-id: ${instanceId}
  ports:
    - port: 8081
      targetPort: 8081
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: domain-bff
  labels:
    app: domain-bff
    osb-instance-id: ${instanceId}
spec:
  ingressClassName: nginx
  rules:
    - host: domain-${instanceId}.localhost
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: domain-bff
                port:
                  number: 8081
$tpl$,
    TRUE
);

INSERT INTO workflow_definitions (
    id, name, description, kind, n8n_webhook_path, n8n_workflow_id, enabled
) VALUES
('wf-domain-provision', 'Domain Service Provision', 'Create realm, OIDC client and domain stack', 'PROVISION', '/webhook/osb-domain-provision', 'osbWfDomainProvision', TRUE),
('wf-domain-deprovision', 'Domain Service Deprovision', 'Delete domain stack and realm', 'DEPROVISION', '/webhook/osb-domain-deprovision', 'osbWfDomainDeprovision', TRUE),
('wf-domain-update', 'Domain Service Update', 'Re-apply domain stack', 'UPDATE', '/webhook/osb-domain-update', 'osbWfDomainUpdate', TRUE),
('wf-domain-get-instance', 'Domain Service Get Instance', 'Read domain stack', 'GET_INSTANCE', '/webhook/osb-domain-get-instance', 'osbWfDomainGetInstance', TRUE),
('wf-domain-instance-last-op', 'Domain Service Instance Last Op', 'Read domain stack readiness', 'INSTANCE_LAST_OPERATION', '/webhook/osb-domain-instance-last-operation', 'osbWfDomainInstanceLastOp', TRUE);

INSERT INTO workflow_client_types (workflow_id, client_type) VALUES
    ('wf-domain-provision', 'HTTP'),
    ('wf-domain-provision', 'KUBERNETES'),
    ('wf-domain-deprovision', 'HTTP'),
    ('wf-domain-deprovision', 'KUBERNETES'),
    ('wf-domain-update', 'KUBERNETES'),
    ('wf-domain-get-instance', 'KUBERNETES'),
    ('wf-domain-instance-last-op', 'KUBERNETES');

INSERT INTO workflow_http_clients (workflow_id, http_client_id) VALUES
    ('wf-domain-provision', 'http-keycloak-admin'),
    ('wf-domain-deprovision', 'http-keycloak-admin');

INSERT INTO workflow_kubernetes_clients (workflow_id, kubernetes_client_id)
SELECT id, 'k8s-local-dev' FROM workflow_definitions WHERE id LIKE 'wf-domain-%';

INSERT INTO workflow_templates (workflow_id, template_id) VALUES
    ('wf-domain-provision', 'tpl-domain-realm-create'),
    ('wf-domain-provision', 'tpl-domain-client-create'),
    ('wf-domain-provision', 'tpl-domain-stack'),
    ('wf-domain-deprovision', 'tpl-domain-stack'),
    ('wf-domain-deprovision', 'tpl-domain-realm-delete'),
    ('wf-domain-update', 'tpl-domain-stack'),
    ('wf-domain-get-instance', 'tpl-domain-stack'),
    ('wf-domain-instance-last-op', 'tpl-domain-stack');

INSERT INTO offering_workflows (service_id, kind, workflow_id)
SELECT 'domain-service', kind, id
FROM workflow_definitions
WHERE id LIKE 'wf-domain-%' AND enabled
  AND EXISTS (SELECT 1 FROM service_offerings WHERE id = 'domain-service');
