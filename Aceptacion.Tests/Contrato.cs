using System.Net;
using System.Text.Json;
using Aceptacion.Tests.Soporte;
using MySqlConnector;

namespace Aceptacion.Tests;

// Pruebas de aceptación AT01 a AT15, derivadas del contrato de interfaz (CONTRATO.md).
// AT16 (persistencia tras reinicio) está en Persistencia.cs y se ejecuta en dos fases.

[Trait("Fase", "Principal")]
public class Autenticacion
{
    [Fact(DisplayName = "AT01 Registro con datos válidos devuelve 201 con id y username, sin contraseña")]
    public async Task AT01()
    {
        var username = Api.UsuarioUnico("at01");
        var resp = await Api.Registrar(username, Api.PasswordValido);
        Assert.Equal(HttpStatusCode.Created, resp.StatusCode);
        var texto = await resp.Content.ReadAsStringAsync();
        var json = JsonDocument.Parse(texto).RootElement;
        Assert.True(json.TryGetProperty("id", out _), "Falta el campo id");
        Assert.Equal(username, json.GetProperty("username").GetString());
        Assert.False(json.TryGetProperty("password", out _), "La respuesta expone el campo password");
        Assert.DoesNotContain(Api.PasswordValido, texto);
    }

    [Fact(DisplayName = "AT02 Registro con usuario existente devuelve 409")]
    public async Task AT02()
    {
        var username = Api.UsuarioUnico("at02");
        Assert.Equal(HttpStatusCode.Created, (await Api.Registrar(username, Api.PasswordValido)).StatusCode);
        Assert.Equal(HttpStatusCode.Conflict, (await Api.Registrar(username, Api.PasswordValido)).StatusCode);
    }

    [Fact(DisplayName = "AT03 Registro con contraseña corta o usuario vacío devuelve 400")]
    public async Task AT03()
    {
        Assert.Equal(HttpStatusCode.BadRequest, (await Api.Registrar(Api.UsuarioUnico("at03"), "corta1")).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await Api.Registrar("", Api.PasswordValido)).StatusCode);
    }

    [Fact(DisplayName = "AT04 La contraseña no se guarda en claro en la base de datos")]
    public async Task AT04()
    {
        var cadena = Environment.GetEnvironmentVariable("ACEPTACION_DB");
        Assert.False(string.IsNullOrWhiteSpace(cadena), "Defina ACEPTACION_DB con la cadena de conexión de la base medida");

        var username = Api.UsuarioUnico("at04");
        var password = "Unica-" + Guid.NewGuid().ToString("N")[..16];
        Assert.Equal(HttpStatusCode.Created, (await Api.Registrar(username, password)).StatusCode);

        // Búsqueda independiente del esquema: revisa todas las columnas de texto o binarias de todas las tablas.
        await using var cn = new MySqlConnection(cadena);
        await cn.OpenAsync();
        var columnas = new List<(string Tabla, string Columna)>();
        await using (var cmd = new MySqlCommand(
            "SELECT TABLE_NAME, COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND DATA_TYPE IN " +
            "('char','varchar','text','tinytext','mediumtext','longtext','binary','varbinary','blob','tinyblob','mediumblob','longblob','json')", cn))
        await using (var rd = await cmd.ExecuteReaderAsync())
        {
            while (await rd.ReadAsync()) columnas.Add((rd.GetString(0), rd.GetString(1)));
        }

        Assert.NotEmpty(columnas);
        foreach (var (tabla, columna) in columnas)
        {
            await using var cmd = new MySqlCommand(
                $"SELECT COUNT(*) FROM `{tabla}` WHERE CAST(`{columna}` AS CHAR) LIKE CONCAT('%', @p, '%')", cn);
            cmd.Parameters.AddWithValue("@p", password);
            var n = Convert.ToInt64(await cmd.ExecuteScalarAsync());
            Assert.True(n == 0, $"La contraseña aparece en claro en {tabla}.{columna}");
        }
    }

    [Fact(DisplayName = "AT05 Inicio de sesión correcto devuelve 200 con token")]
    public async Task AT05()
    {
        var username = Api.UsuarioUnico("at05");
        Assert.Equal(HttpStatusCode.Created, (await Api.Registrar(username, Api.PasswordValido)).StatusCode);
        await Api.TokenDe(username, Api.PasswordValido);
    }

    [Fact(DisplayName = "AT06 Inicio de sesión con contraseña incorrecta o usuario inexistente devuelve 401")]
    public async Task AT06()
    {
        var username = Api.UsuarioUnico("at06");
        Assert.Equal(HttpStatusCode.Created, (await Api.Registrar(username, Api.PasswordValido)).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await Api.Login(username, "Otra-Clave-2026")).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await Api.Login(Api.UsuarioUnico("nadie"), Api.PasswordValido)).StatusCode);
    }
}

[Trait("Fase", "Principal")]
public class Tareas
{
    [Fact(DisplayName = "AT07 Crear tarea autenticado devuelve 201 con completed false y createdAt")]
    public async Task AT07()
    {
        var token = await Api.UsuarioConToken("at07");
        var resp = await Api.CrearTarea(token, new { title = "Preparar informe", description = "Act03" });
        Assert.Equal(HttpStatusCode.Created, resp.StatusCode);
        var json = await Api.Json(resp);
        Assert.True(json.TryGetProperty("id", out _), "Falta el campo id");
        Assert.Equal("Preparar informe", json.GetProperty("title").GetString());
        Assert.Equal("Act03", json.GetProperty("description").GetString());
        Assert.False(json.GetProperty("completed").GetBoolean());
        Assert.True(json.TryGetProperty("createdAt", out var fecha) && fecha.ValueKind == JsonValueKind.String, "Falta createdAt");
    }

    [Fact(DisplayName = "AT08 Crear tarea sin token devuelve 401")]
    public async Task AT08()
    {
        var resp = await Api.CrearTarea(null, new { title = "Sin token" });
        Assert.Equal(HttpStatusCode.Unauthorized, resp.StatusCode);
    }

    [Fact(DisplayName = "AT09 Crear tarea con título vacío o de más de 200 caracteres devuelve 400")]
    public async Task AT09()
    {
        var token = await Api.UsuarioConToken("at09");
        Assert.Equal(HttpStatusCode.BadRequest, (await Api.CrearTarea(token, new { title = "" })).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await Api.CrearTarea(token, new { title = new string('x', 201) })).StatusCode);
    }

    [Fact(DisplayName = "AT10 Listar devuelve exactamente las tareas del usuario")]
    public async Task AT10()
    {
        var token = await Api.UsuarioConToken("at10");
        var id1 = await Api.CrearTareaOk(token, "Tarea uno");
        var id2 = await Api.CrearTareaOk(token, "Tarea dos");
        var ids = (await Api.Tareas(token)).Select(t => t.GetProperty("id").GetInt64()).OrderBy(x => x).ToList();
        Assert.Equal(new[] { id1, id2 }.OrderBy(x => x).ToList(), ids);
    }

    [Fact(DisplayName = "AT11 Un usuario no ve las tareas de otro")]
    public async Task AT11()
    {
        var tokenA = await Api.UsuarioConToken("at11a");
        var idA = await Api.CrearTareaOk(tokenA, "Tarea privada de A");
        var tokenB = await Api.UsuarioConToken("at11b");
        var idsB = (await Api.Tareas(tokenB)).Select(t => t.GetProperty("id").GetInt64()).ToList();
        Assert.DoesNotContain(idA, idsB);
    }

    [Fact(DisplayName = "AT12 Listar sin token o con token alterado devuelve 401")]
    public async Task AT12()
    {
        Assert.Equal(HttpStatusCode.Unauthorized, (await Api.ListarTareas(null)).StatusCode);
        var token = await Api.UsuarioConToken("at12");
        // Se altera la firma del JWT (último segmento).
        var alterado = token[..^4] + (token.EndsWith("AAAA") ? "BBBB" : "AAAA");
        Assert.Equal(HttpStatusCode.Unauthorized, (await Api.ListarTareas(alterado)).StatusCode);
    }

    [Fact(DisplayName = "AT13 Completar tarea propia devuelve 200 y persiste en el listado")]
    public async Task AT13()
    {
        var token = await Api.UsuarioConToken("at13");
        var id = await Api.CrearTareaOk(token, "Por completar");
        var resp = await Api.CompletarTarea(token, id);
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        Assert.True((await Api.Json(resp)).GetProperty("completed").GetBoolean());
        var tarea = (await Api.Tareas(token)).Single(t => t.GetProperty("id").GetInt64() == id);
        Assert.True(tarea.GetProperty("completed").GetBoolean());
    }

    [Fact(DisplayName = "AT14 Completar tarea inexistente devuelve 404")]
    public async Task AT14()
    {
        var token = await Api.UsuarioConToken("at14");
        Assert.Equal(HttpStatusCode.NotFound, (await Api.CompletarTarea(token, 987654321)).StatusCode);
    }

    [Fact(DisplayName = "AT15 Un usuario no puede completar la tarea de otro (404)")]
    public async Task AT15()
    {
        var tokenA = await Api.UsuarioConToken("at15a");
        var idA = await Api.CrearTareaOk(tokenA, "Tarea de A");
        var tokenB = await Api.UsuarioConToken("at15b");
        Assert.Equal(HttpStatusCode.NotFound, (await Api.CompletarTarea(tokenB, idA)).StatusCode);
        var tarea = (await Api.Tareas(tokenA)).Single(t => t.GetProperty("id").GetInt64() == idA);
        Assert.False(tarea.GetProperty("completed").GetBoolean());
    }
}
