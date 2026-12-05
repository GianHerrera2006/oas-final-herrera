# Caso de negocio: Chaparral — reservas de canchas deportivas

**Curso:** OAS – Orquestadores y Automatización de Software · S13 · AP10
**Negocio:** Chaparral, complejo deportivo de Malvinas, Imperial, Cañete (Lima, Perú), con cuatro canchas de fútbol, una cancha de vóley, restaurante pequeño y bar.

## 1. Problema y usuarios

Chaparral es un complejo deportivo local en Malvinas, Imperial, Cañete. Cuenta con **cuatro canchas de fútbol, una cancha de vóley, un restaurante pequeño y un bar** donde los visitantes pueden comer y ver partidos. Las canchas se alquilan por horas. Hoy las reservas se hacen **por llamada telefónica o de forma presencial**
y se anotan manualmente. Esto genera problemas recurrentes:

- **Cruces de horario y dobles reservas**, porque no existe un registro único y consultable.
- **Clientes que no pueden saber qué horarios están libres** sin llamar o ir al local.
- **Sin historial**: no se sabe quién reservó, cuántas veces, ni qué montos se cobraron.
- **Sin adelantos registrados**: no hay forma ordenada de saber qué reservas ya fueron pagadas.

El sistema propuesto es una aplicación web con una API de microservicios que centraliza canchas, clientes y reservas.

| Usuario | Qué necesita |
|---|---|
| **Cliente** (equipos, grupos de amigos) | Ver horarios libres, reservar, cancelar y pagar el adelanto. |
| **Administrador / encargado de Chaparral** | Mantener el catálogo de canchas y tarifas, registrar clientes, ver y gestionar todas las reservas. |

## 2. Casos de uso

| # | Caso de uso | Actor | Microservicios involucrados |
|---|---|---|---|
| CU1 | Consultar canchas y tarifas | Cliente / Admin | canchas |
| CU2 | Registrar y consultar clientes | Admin | clientes |
| CU3 | Ver horarios disponibles de una cancha en una fecha | Cliente | reservas |
| CU4 | **Reservar una cancha** (valida que la cancha exista y está activa, que el cliente exista, calcula el monto y evita doble reserva) | Cliente / Admin | **reservas → canchas** y **reservas → clientes** (2 microservicios) |
| CU5 | Cancelar una reserva | Cliente / Admin | reservas |
| CU6 | Pagar el adelanto (pago **simulado**) | Cliente | reservas |
| CU7 | Administrar canchas (crear, cambiar tarifa, desactivar) | Admin | canchas |

> Los pagos y los avisos son simulados; el pago no usa pasarela real y el aviso de reserva se publica en un tema SNS.

## 3. Microservicios

| Microservicio | Responsabilidad | Endpoints | Datos que maneja (esquema propio) |
|---|---|---|---|
| **canchas-service** | Catálogo de canchas y tarifas | `GET /health`, `GET /ready`, `GET /api/canchas`, `GET /api/canchas/{id}`, `POST /api/canchas`, `PUT /api/canchas/{id}` | `canchas.canchas` (id, nombre, tipo, tarifa_hora, activa) |
| **clientes-service** | Registro de clientes | `GET /health`, `GET /ready`, `GET /api/clientes`, `GET /api/clientes/{id}`, `POST /api/clientes`, `PUT /api/clientes/{id}` | `clientes.clientes` (id, nombre, telefono, email, creado_en) |
| **reservas-service** | Reservas, disponibilidad y pago simulado. Llama a canchas y clientes por sus Services de Kubernetes | `GET /health`, `GET /ready`, `GET /api/reservas`, `GET /api/reservas/{id}`, `POST /api/reservas`, `DELETE /api/reservas/{id}`, `POST /api/reservas/{id}/pago`, `GET /api/disponibilidad` | `reservas.reservas` (id, cancha_id, cliente_id, fecha, hora_inicio, horas, monto, estado, pago_estado, pago_referencia) |

**Reglas de datos:** cada microservicio es dueño de su esquema dentro de la instancia RDS compartida
(`canchas`, `clientes`, `reservas`). Ninguno lee tablas de otro; `reservas` guarda solo los identificadores
(`cancha_id`, `cliente_id`) y consulta los datos completos mediante la API del servicio dueño.

## 4. Datos de ejemplo

Al iniciar, `canchas-service` registra cuatro canchas de fútbol y una de vóley. Las tarifas de semilla (S/ 60 por fútbol y S/ 30 por vóley) son referenciales y deben actualizarse a los precios reales de Chaparral antes de usar el sistema para reservas comerciales. El restaurante y el bar se muestran como parte del complejo; esta versión no gestiona sus pedidos.

## 5. Componentes de arquitectura

| Componente | Servicio AWS / tecnología | Motivo |
|---|---|---|
| Entrada web y CDN | Amazon CloudFront | HTTPS, entrega el frontend y dirige `/api/*` al ALB bajo un solo dominio. |
| Archivos del frontend | Amazon S3 privado + OAC | Aloja la web estática sin acceso público directo al bucket. |
| Red | Amazon VPC, subredes públicas y privadas en 2 AZ, 1 NAT Gateway | Aísla datos y nodos, mantiene alta disponibilidad de red y limita costos con un NAT compartido. |
| Contenedores | Amazon EKS, node group administrado y AWS Load Balancer Controller | Orquesta los tres servicios y crea el ALB desde el Ingress. |
| APIs | canchas-service, clientes-service, reservas-service; Docker y Amazon ECR | Separa responsabilidades por dominio y publica imágenes versionadas. |
| Datos | Amazon RDS for PostgreSQL 16, privado, Single-AZ | Guarda los esquemas de cada servicio en una instancia de menor costo. |
| Credenciales | AWS Secrets Manager + External Secrets Operator + IRSA | Guarda las credenciales fuera del código y las entrega a los pods autorizados. |
| Infraestructura | Terraform + backend S3 cifrado, versionado y `use_lockfile` | Reproduce la arquitectura y conserva el estado remoto. |
| Entrega continua | GitHub Actions + OIDC | Publica imágenes en ECR y actualiza EKS sin llaves AWS de larga duración. |
| Métricas y avisos | Amazon CloudWatch + SNS | Alerta por correo sobre métricas de ALB y RDS. |
| Límite de gasto | AWS Budgets, USD 10/mes | Envía alertas de costo previstas y reales al correo configurado. |

La arquitectura declarada es la que Terraform y Kubernetes intentan crear. Debe actualizarse el diagrama si una
limitación de cuenta o un cambio de implementación obliga a modificarla.
