package io.osb.api.resource.admin;

import io.osb.domain.workflows.WorkflowDefinitionRepository;
import io.osb.domain.workflows.WorkflowKind;
import jakarta.inject.Inject;
import jakarta.persistence.EntityManager;
import jakarta.transaction.Transactional;
import jakarta.ws.rs.Consumes;
import jakarta.ws.rs.GET;
import jakarta.ws.rs.PUT;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.PathParam;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.MediaType;
import java.util.ArrayList;
import java.util.List;

/** Reads and replaces the workflows bound to one offering. */
@Path("/api/admin/offerings/{serviceId}/workflows")
@Produces(MediaType.APPLICATION_JSON)
@Consumes(MediaType.APPLICATION_JSON)
public class OfferingWorkflowsAdminResource {

    @Inject
    EntityManager entityManager;

    @Inject
    WorkflowDefinitionRepository workflows;

    @GET
    public List<Binding> list(@PathParam("serviceId") String serviceId) {
        @SuppressWarnings("unchecked")
        List<Object[]> rows = entityManager.createNativeQuery(
                        "SELECT kind, workflow_id FROM offering_workflows WHERE service_id = ?1 ORDER BY kind")
                .setParameter(1, serviceId)
                .getResultList();
        List<Binding> bindings = new ArrayList<>();
        for (Object[] row : rows) {
            bindings.add(new Binding(String.valueOf(row[0]), String.valueOf(row[1])));
        }
        return bindings;
    }

    @PUT
    @Transactional
    public List<Binding> replace(@PathParam("serviceId") String serviceId, List<Binding> bindings) {
        if (bindings == null) {
            throw new IllegalArgumentException("bindings are required");
        }
        entityManager.createNativeQuery("DELETE FROM offering_workflows WHERE service_id = ?1")
                .setParameter(1, serviceId)
                .executeUpdate();
        for (Binding binding : bindings) {
            WorkflowKind.valueOf(binding.kind());
            workflows.findById(binding.workflowId())
                    .orElseThrow(() -> new IllegalArgumentException("workflow not found: " + binding.workflowId()));
            entityManager.createNativeQuery(
                            "INSERT INTO offering_workflows (service_id, kind, workflow_id) VALUES (?1, ?2, ?3)")
                    .setParameter(1, serviceId)
                    .setParameter(2, binding.kind())
                    .setParameter(3, binding.workflowId())
                    .executeUpdate();
        }
        return list(serviceId);
    }

    public record Binding(String kind, String workflowId) {
    }
}
