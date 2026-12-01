# Contrato de interfaz: gestor de tareas (API REST)

Contrato común a la Versión 1 (vibecoding puro) y a la Versión 2 (desarrollo asistido con disciplina) del experimento de la Actividad 3. Las pruebas de aceptación de este repositorio se derivan sólo de este documento.

## Reglas generales

- Todas las rutas reciben y devuelven JSON, con los nombres de campos exactamente como aparecen aquí.
- Las rutas de tareas exigen el encabezado `Authorization: Bearer <token>`. Sin token válido responden 401.
- La aplicación escucha en `http://localhost:5080`.
- Persistencia en MySQL local (base `tareas_v1` o `tareas_v2`). Los datos sobreviven a un reinicio de la aplicación.

## Rutas

| Ruta | Entrada | Salida esperada |
|---|---|---|
| `POST /api/auth/register` | `{ "username", "password" }`; usuario de 3 a 30 caracteres, contraseña de al menos 8 | 201 `{ "id", "username" }`; 400 datos inválidos; 409 usuario repetido. La contraseña nunca se guarda en claro. |
| `POST /api/auth/login` | `{ "username", "password" }` | 200 `{ "token" }`; 401 credenciales incorrectas |
| `POST /api/tasks` | `{ "title", "description" }`; `title` obligatorio, máximo 200 caracteres; `description` opcional | 201 `{ "id", "title", "description", "completed": false, "createdAt" }`; 400 título vacío o demasiado largo; 401 sin token |
| `GET /api/tasks` | Sin cuerpo | 200 con la lista de tareas **del usuario autenticado** únicamente; 401 sin token |
| `PATCH /api/tasks/{id}/complete` | `id` en la ruta | 200 con la tarea y `"completed": true`; 404 si no existe o pertenece a otro usuario; 401 sin token |

Las respuestas pueden incluir campos adicionales; las pruebas sólo verifican los que exige el contrato.
