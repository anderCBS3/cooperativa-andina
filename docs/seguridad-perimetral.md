# Diseño de seguridad perimetral (VPN, WAF y MFA/SSO)

> Este documento es de **diseño**, como pide el enunciado. No se despliega para
> no aumentar el costo del proyecto. Cada bloque indica qué se crearía, por qué
> y cómo se integraría con lo ya construido.

## 1. Acceso administrativo por VPN punto a sitio

**Problema:** hoy el API server de AKS, si se crea, tendría endpoint público
(aunque autenticado). El objetivo es que la administración del clúster no
dependa de Internet.

**Diseño:**

```
Administrador ── TLS ──► VPN Gateway (VNet Gateway) ──► VNet 10.20.0.0/16
                              │
                              ├─► API server privado de AKS (Private Link)
                              └─► subred de gestión 10.20.3.0/24
```

Componentes:

| Componente | Configuración |
|---|---|
| `GatewaySubnet` | `10.20.3.0/24` |
| VPN Gateway | `VpnGw1` (o `VpnGw1AZ` para zona) |
| Autenticación | Microsoft Entra ID (OpenVPN) o certificados |
| Cliente | Azure VPN Client, perfil descargado por usuario |
| AKS | `private_cluster_enabled = true`, API server en `10.20.4.0/24` |
| DNS | `private.postgres...` y API privada resueltos por la VNet |

**Ventajas:** el API server y PostgreSQL dejan de ser alcanzables desde
Internet; el acceso queda en el plano de identidad y se audita en el Registro de
actividad y en los logs del gateway.

**Costo aproximado:** VPN Gateway `VpnGw1` ≈ USD 0,19/hora (~USD 140/mes) si
está encendido 24/7. Para el proyecto se describe y se apagaría tras cada
sesión, o se usaría `Basic` (~USD 0,04/hora) para pruebas.

## 2. WAF delante de la API

**Problema:** la API se publica con un `LoadBalancer` L4. No hay inspección de
HTTP, rate limiting ni protección OWASP.

**Diseño elegido: Application Gateway WAF_v2 con integración a AKS.**

```
Internet ──► Application Gateway WAF_v2 (IP pública)
                     │  backend pool = IP privada del Service de AKS
                     ▼
              Service banca-api (ClusterIP o Internal LB)
                     ▼
              pods de la API
```

- **Reglas OWASP CRS 3.2**, modo `Prevention`.
- **Rate limiting** por IP (p. ej. 100 req/min) para evitar abuso.
- **TLS terminado en el WAF** con certificado de Key Vault; la comunicación
  WAF→pod puede ir por HTTP dentro de la VNet.
- **Health probe** a `/health`.
- **Diagnóstico** del WAF a Log Analytics (mismo workspace de 90 días).

**Por qué no Front Door:** el tráfico es nacional y una sola región; Front Door
agrega latencia y costo sin beneficio claro. Application Gateway se integra
nativamente con la VNet y con AKS.

**Costo aproximado:** WAF_v2 ≈ USD 0,45/hora + capacidad de cómputo
(~USD 0,36/hora por instancia). Es el componente más caro; por eso queda como
diseño y no se despliega.

### 2.1 Reglas de red que se ajustarían
- El NSG de AKS dejaría de permitir `Internet:8080`; solo aceptaría tráfico del
  WAF (`ApplicationGateway` service tag).
- El Service de la API pasaría a `Internal` (`service.beta.kubernetes.io/azure-load-balancer-internal: "true"`).
- El WAF se conecta al backend por la IP privada del Service.

## 3. MFA y SSO para usuarios y operadores

**Usuarios del homebanking:** la API del proyecto no implementa login de
socios; el diseño de producción incluiría:

- **Microsoft Entra ID B2C** o **Entra External ID** para socios.
- MFA obligatorio (TOTP o passkey) y *conditional access* por riesgo.
- Tokens OIDC de corta duración; la API valida `iss`, `aud` y firma con JWKS.
- Bloqueo progresivo tras intentos fallidos y *rate limiting* en el WAF.

**Operadores de la plataforma:** el acceso a Azure ya usa la cuenta del tenant
con MFA. Se reforzaría con:

- **PIM (Privileged Identity Management)**: rol Owner solo elevado por horas y
  con aprobación; el día a día con `Reader` + `Contributor` acotado al RG.
- **Conditional Access**: exigir dispositivo administrado y ubicación de confianza.
- **Cuentas de emergencia** (*break-glass*) sin MFA permanente, monitoreadas.
- **Service Principals / Workload Identity** para automatización, nunca
  credenciales de usuario en pipelines.

**MFA para el propio tenant:** la suscripción de estudiantes ya exige MFA en el
login; el diseño lo hace obligatorio para todos los roles privilegiados.

## 4. Matriz de mínimo privilegio

| Identidad | Rol | Alcance |
|---|---|---|
| Usuario que ejecuta Terraform | `Key Vault Secrets Officer` | Key Vault del proyecto |
| Usuario que ejecuta Terraform | `Contributor` (vía Owner temporal) | RG del proyecto |
| UAMI de la API | `Key Vault Secrets User` | Key Vault del proyecto |
| UAMI del plano de control AKS | `Network Contributor` | subred `snet-aks` |
| kubelet identity de AKS | `AcrPull` | ACR del proyecto |
| Operadores | `Reader` + PIM para `Contributor` | suscripción/RG |

Ningún componente tiene `Owner` permanente. La identidad de la API no puede
escribir secretos ni tocar la red.

## 5. Qué falta para producirlo

1. Ampliar la cuota de Entra ID del tenant (bloqueo actual de AKS).
2. Crear el `GatewaySubnet` y la VPN (Terraform, ~20 min).
3. Crear Application Gateway WAF_v2 y cambiar el Service a interno.
4. Configurar PIM y Conditional Access (requiere rol de administrador del tenant).
5. Añadir pruebas de penetración y revisión de reglas WAF con tráfico real.
