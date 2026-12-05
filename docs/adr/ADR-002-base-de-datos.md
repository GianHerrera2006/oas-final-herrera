# ADR-002: Base de datos y reparto de datos entre microservicios

**Estado:** Aceptada

## Contexto
Se requiere al menos una base en Amazon RDS (PostgreSQL o MySQL), privada, donde cada microservicio sea dueño de
sus tablas y ninguno lea datos de otro. Los créditos del plan gratuito limitan a una instancia db.t4g.micro Single-AZ.

## Opciones evaluadas
1. **Una instancia RDS por microservicio.** Aislamiento máximo, pero triplica el costo y supera los créditos.
2. **DynamoDB.** Barato y escalable, pero la práctica pide RDS y el negocio es relacional (reservas con restricciones de horario).
3. **Una instancia RDS PostgreSQL con un esquema por servicio.** Aislamiento lógico al costo de una sola instancia.
4. **Un esquema compartido.** Rápido, pero rompe la propiedad de datos.

## Decisión
Opción 3: **PostgreSQL 16 en RDS db.t4g.micro**, 20 GB gp3, Single-AZ, en subredes privadas, `Publicly accessible: No`.
Esquemas `canchas`, `clientes` y `reservas`; cada servicio crea y usa solo el suyo (`search_path` fijo).
`reservas` almacena `cancha_id` y `cliente_id` **sin llave foránea** entre esquemas y valida contra las APIs.
El security group solo acepta el puerto 5432 desde los nodos del clúster. Las credenciales las genera Terraform y viven en
**Secrets Manager**; External Secrets Operator las entrega a los pods como Secret de Kubernetes.
La doble reserva se evita con un bloqueo asesor (`pg_advisory_xact_lock`) por cancha dentro de la transacción.

## Consecuencias
- Costo mínimo y un solo punto de respaldo/operación.
- El aislamiento entre servicios es por convención y código, no por permisos de base de datos. Mejora futura: un usuario de BD por esquema.
- Una sola instancia es un punto único de falla (Single-AZ). Aceptable para una práctica efímera; en producción se usaría Multi-AZ.

## Costo
db.t4g.micro ≈ 12 USD/mes + 2.5 USD de almacenamiento si estuviera 24/7; en la práctica, centavos por sesión.
