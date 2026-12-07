###############################################################################
# Alertas (3) — llegan por correo al grupo
###############################################################################

# 1) Errores de la API: afecta directamente al socio.
resource "azurerm_monitor_scheduled_query_rules_alert_v2" "errores" {
  name                = "alerta-errores-api"
  resource_group_name = var.resource_group_name
  location            = var.location
  display_name        = "API de banca: errores en los últimos 5 minutos"
  description         = "Se dispara cuando la API registra más de 3 eventos ERROR en 5 minutos."
  severity            = 2
  enabled             = true

  evaluation_frequency = "PT1M"
  window_duration      = "PT5M"
  scopes               = [var.log_analytics_id]

  criteria {
    query                   = <<-KQL
      ContainerLogV2
      | where ContainerName =~ "api"
      | extend d = parse_json(LogMessage)
      | where tostring(d.nivel) == "ERROR"
      | summarize Errores = count()
    KQL
    time_aggregation_method = "Count"
    operator                = "GreaterThan"
    threshold               = 3

    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  action {
    action_groups = [var.action_group_id]
  }
  tags = var.tags
}

# 2) Latencia p95 > 500 ms: incumple el SLO y el socio lo siente.
resource "azurerm_monitor_scheduled_query_rules_alert_v2" "latencia" {
  name                = "alerta-latencia-p95"
  resource_group_name = var.resource_group_name
  location            = var.location
  display_name        = "API de banca: latencia p95 mayor a 500 ms"
  description         = "Se dispara cuando el percentil 95 de la latencia supera los 500 ms del SLO."
  severity            = 2
  enabled             = true

  evaluation_frequency = "PT1M"
  window_duration      = "PT5M"
  scopes               = [var.log_analytics_id]

  criteria {
    query                   = <<-KQL
      ContainerLogV2
      | where ContainerName =~ "api"
      | extend d = parse_json(LogMessage)
      | where isnotnull(d.ms)
      | summarize p95_ms = percentile(toreal(d.ms), 95)
    KQL
    metric_measure_column   = "p95_ms"
    time_aggregation_method = "Maximum"
    operator                = "GreaterThan"
    threshold               = 500

    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  action {
    action_groups = [var.action_group_id]
  }
  tags = var.tags
}

# 3) Disponibilidad: eventos de Kubernetes que indican pods caídos o sin agendar.
resource "azurerm_monitor_scheduled_query_rules_alert_v2" "disponibilidad" {
  name                = "alerta-disponibilidad-pods"
  resource_group_name = var.resource_group_name
  location            = var.location
  display_name        = "AKS: pods con fallas o sin agendar"
  description         = "Se dispara con eventos BackOff, Unhealthy o FailedScheduling en el clúster."
  severity            = 1
  enabled             = true

  evaluation_frequency = "PT1M"
  window_duration      = "PT5M"
  scopes               = [var.log_analytics_id]

  criteria {
    query                   = <<-KQL
      KubeEvents
      | where Reason in ("BackOff", "Unhealthy", "Failed", "FailedScheduling")
      | summarize Eventos = count()
    KQL
    time_aggregation_method = "Count"
    operator                = "GreaterThan"
    threshold               = 2

    failing_periods {
      minimum_failing_periods_to_trigger_alert = 1
      number_of_evaluation_periods             = 1
    }
  }

  action {
    action_groups = [var.action_group_id]
  }
  tags = var.tags
}

###############################################################################
# Tablero con tráfico, errores, latencia p95, SLO y uso de nodos
###############################################################################
locals {
  paneles = [
    {
      titulo = "Tráfico: peticiones cada 5 min"
      query  = "ContainerLogV2 | where ContainerName =~ \"api\" | extend d = parse_json(LogMessage) | where tostring(d.evento) in (\"consulta_saldo\", \"transferencia_realizada\", \"transferencia_rechazada\") | summarize Peticiones = count() by bin(TimeGenerated, 5m) | render timechart"
      x      = 0
      y      = 0
    },
    {
      titulo = "Errores cada 5 min"
      query  = "ContainerLogV2 | where ContainerName =~ \"api\" | extend d = parse_json(LogMessage) | where tostring(d.nivel) == \"ERROR\" | summarize Errores = count() by bin(TimeGenerated, 5m) | render timechart"
      x      = 6
      y      = 0
    },
    {
      titulo = "Latencia p95 (ms)"
      query  = "ContainerLogV2 | where ContainerName =~ \"api\" | extend d = parse_json(LogMessage) | where isnotnull(d.ms) | summarize p95_ms = percentile(toreal(d.ms), 95) by bin(TimeGenerated, 5m) | render timechart"
      x      = 0
      y      = 4
    },
    {
      titulo = "Cumplimiento del SLO (% < 500 ms y sin error)"
      query  = "ContainerLogV2 | where ContainerName =~ \"api\" | extend d = parse_json(LogMessage) | where isnotnull(d.ms) | summarize Total = count(), Buenos = countif(toreal(d.ms) < 500 and tostring(d.nivel) != \"ERROR\") | extend SLO_pct = round(100.0 * Buenos / Total, 3) | project SLO_pct"
      x      = 6
      y      = 4
    },
    {
      titulo = "Uso de CPU de los nodos (nanoCores)"
      query  = "Perf | where ObjectName == \"K8SNode\" and CounterName == \"cpuUsageNanoCores\" | summarize CPU_nanoCores = avg(CounterValue) by Computer, bin(TimeGenerated, 5m) | render timechart"
      x      = 0
      y      = 8
    },
    {
      titulo = "Réplicas de la API por pod"
      query  = "KubePodInventory | where Namespace == \"banca\" and ContainerStatus == \"running\" | summarize Replicas = dcount(PodUid) by bin(TimeGenerated, 5m) | render timechart"
      x      = 6
      y      = 8
    },
  ]

  partes = {
    for i, p in local.paneles : tostring(i) => {
      position = {
        x       = p.x
        y       = p.y
        colSpan = 6
        rowSpan = 4
      }
      metadata = {
        inputs = [
          { name = "resourceId", value = var.log_analytics_id },
        ]
        type = "Extension/Microsoft_OperationsManagementSuite_Workspace/PartType/LogsDashboardPart"
        settings = {
          content = {
            Query   = p.query
            Version = 2
            Title   = p.titulo
          }
          resourceId = var.log_analytics_id
        }
      }
    }
  }
}

resource "azurerm_portal_dashboard" "this" {
  name                = "dash-coop-andina"
  resource_group_name = var.resource_group_name
  location            = var.location
  dashboard_properties = jsonencode({
    lenses = {
      "0" = {
        order = 0
        parts = local.partes
      }
    }
    metadata = { model = {} }
  })
  tags = var.tags
}
