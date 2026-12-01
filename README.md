# vibecoding-aceptacion

Pruebas de aceptación y procedimiento de medición del experimento de la Actividad 3 del Seminario de Programación de Computadoras (Doctorado en Sistemas Computacionales). Autor: Emanuel Téllez.

El experimento compara dos versiones de la misma API de gestor de tareas, construidas con Claude Code (Anthropic):

- Versión 1, vibecoding puro: https://github.com/enrykez/tareas-v1-vibecoding
- Versión 2, desarrollo asistido con disciplina: https://github.com/enrykez/tareas-v2-disciplina

Ambas versiones se miden con las mismas pruebas, la misma configuración del analizador y el mismo script. Las pruebas no se mostraron al asistente en ninguna de las dos versiones.

## Contenido

| Archivo | Qué es |
|---|---|
| `CONTRATO.md` | Contrato de interfaz común: rutas, entradas y salidas |
| `Aceptacion.Tests/` | 16 pruebas de aceptación de caja negra (xUnit + `HttpClient`) contra la API en ejecución |
| `medir.ps1` | Script que mide una versión: analizador estático, pruebas y cobertura |
| `resultados/` | Salidas de cada medición (resumen, TRX, cobertura, SARIF, CSV de hallazgos) |

## Pruebas de aceptación

| ID | Caso | Resultado esperado |
|---|---|---|
| AT01 | Registro con datos válidos | 201 con `id` y `username`, sin contraseña en la respuesta |
| AT02 | Registro con usuario ya existente | 409 |
| AT03 | Registro con contraseña de menos de 8 caracteres o usuario vacío | 400 |
| AT04 | La contraseña no aparece en claro en la base de datos | Ninguna columna de texto contiene la contraseña |
| AT05 | Inicio de sesión correcto | 200 con `token` no vacío |
| AT06 | Contraseña incorrecta o usuario inexistente | 401 |
| AT07 | Crear tarea autenticado | 201 con `completed: false` y `createdAt` |
| AT08 | Crear tarea sin token | 401 |
| AT09 | Título vacío o de más de 200 caracteres | 400 |
| AT10 | Listar tareas propias | 200 con exactamente las tareas creadas por ese usuario |
| AT11 | El usuario B no ve las tareas de A | Lista sin tareas de A |
| AT12 | Listar sin token o con token alterado | 401 |
| AT13 | Completar tarea propia | 200 con `completed: true`; persiste en el listado |
| AT14 | Completar tarea inexistente | 404 |
| AT15 | El usuario B intenta completar la tarea de A | 404 y la tarea de A sigue sin completar |
| AT16 | Reiniciar la aplicación y volver a consultar | El usuario y sus tareas siguen existiendo |

La lista de casos se definió el 26 de noviembre de 2026 en la plantilla del informe, antes de generar código. El código de las pruebas se escribió el 1 de diciembre de 2026, después de generar la Versión 1 y antes de la Versión 2, a partir de este contrato y sin consultar ni adaptar el código de ninguna versión. Las pruebas se validaron contra una implementación mínima de referencia, que no forma parte del experimento. Este orden se declara como limitación en el informe.

## Medición

Requisitos: SDK de .NET 10, MySQL 8 local y la herramienta `dotnet-coverage` (`dotnet tool install -g dotnet-coverage`).

```powershell
.\medir.ps1 -Version V1 -Repo C:\enrykez\github.com\tareas-v1-vibecoding -Proyecto TareasV1.Api\TareasV1.Api.csproj -BaseDatos tareas_v1 -UsuarioBD tareas_v1
```

El script:

1. Exporta el último commit de la versión a carpetas temporales, sin modificar su repositorio.
2. Agrega temporalmente SonarAnalyzer.CSharp 10.37.0.15768 (inyectado con `CustomBeforeMicrosoftCommonProps`, sin modificar los archivos de la versión) y fija como propiedades globales `AnalysisMode=Recommended` y `TreatWarningsAsErrors=false`. Compila el proyecto de la API y sus dependencias (no los proyectos de pruebas) y clasifica los hallazgos. Los hallazgos suprimidos en el código se reportan aparte.
3. Vacía la base de datos de la versión.
4. Inicia la API bajo `dotnet-coverage` con `ASPNETCORE_ENVIRONMENT=Development` y ejecuta AT01 a AT15 y la preparación de AT16. Después reinicia la API, ejecuta AT16 y combina la cobertura de ambas ejecuciones.
5. Calcula la cobertura de líneas y ramas sobre todos los ensamblados de la aplicación (excluidas las pruebas) y guarda las salidas y un `resumen.md` en `resultados/<versión>_<fecha>/`.

### Correspondencia de severidades

| Nivel | Hallazgos incluidos |
|---|---|
| Alto | Reglas de Sonar de severidad Blocker o Critical, y reglas de .NET de la categoría Security |
| Medio | Reglas de Sonar de severidad Major |
| Bajo | Reglas de Sonar Minor o Info, y las demás reglas de .NET |

La severidad de cada regla de Sonar proviene de su propia clasificación (campo `category` del SARIF, p. ej. "Critical Vulnerability" o "Major Code Smell").
