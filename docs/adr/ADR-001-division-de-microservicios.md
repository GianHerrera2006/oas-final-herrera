# ADR-001: División en microservicios y sus fronteras

**Estado:** Aceptada

## Contexto
Chaparral necesita gestionar canchas, clientes y reservas. La práctica exige 3 o más microservicios, cada uno con
una sola responsabilidad, API REST propia y comunicación entre ellos. El sistema es pequeño, lo que importa es
una arquitectura clara y desplegable.

## Opciones evaluadas
1. **Monolito** con todo en una API. Simple, pero incumple el objetivo del curso y no permite escalar por partes.
2. **Dos servicios** (catálogo + reservas). Mezcla clientes con otro dominio.
3. **Tres servicios por dominio** (canchas, clientes, reservas). Cada sustantivo del negocio tiene dueño.
4. **Cuatro o más** (añadir pagos y notificaciones). Más realista, pero multiplica pods en nodos t3.small (límite de ~11 pods por nodo) y costo operativo.

## Decisión
Se eligió la opción 3: **canchas-service**, **clientes-service** y **reservas-service**.
`reservas-service` es el único que orquesta: para crear una reserva consulta a canchas (existencia, estado y tarifa)
y a clientes (existencia) mediante sus Services de Kubernetes (`http://canchas-service`, `http://clientes-service`).
El pago es simulado dentro de reservas porque depende del ciclo de vida de la reserva.

## Consecuencias
- Cada servicio se despliega, escala y falla de forma independiente (solo reservas tiene HPA).
- `reservas` depende de la disponibilidad de otros dos; se mitiga con timeouts y respuesta 503 controlada.
- Una reserva guarda solo ids; si cambia el nombre de un cliente, reservas no se entera (aceptable aquí).

## Costo
Tres pods base (más réplicas del HPA) caben en 2 nodos t3.small sin costo adicional. Un cuarto servicio habría exigido más nodos.
