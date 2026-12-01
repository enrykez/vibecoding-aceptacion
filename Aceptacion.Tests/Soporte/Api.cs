using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;

namespace Aceptacion.Tests.Soporte;

/// <summary>
/// Cliente HTTP de caja negra contra la API en ejecución. No referencia el código de ninguna versión.
/// Configuración por variables de entorno:
///   ACEPTACION_URL  URL base de la API (por defecto http://localhost:5080)
///   ACEPTACION_DB   cadena de conexión MySQL de la base de la versión medida (sólo AT04)
/// </summary>
public static class Api
{
    public static readonly string UrlBase =
        Environment.GetEnvironmentVariable("ACEPTACION_URL")?.TrimEnd('/') ?? "http://localhost:5080";

    public static readonly HttpClient Http = new() { BaseAddress = new Uri(UrlBase + "/"), Timeout = TimeSpan.FromSeconds(15) };

    public const string PasswordValido = "Clave-Segura-2026";

    /// <summary>Nombre de usuario único y válido (entre 3 y 30 caracteres).</summary>
    public static string UsuarioUnico(string prefijo = "u") =>
        $"{prefijo}_{Guid.NewGuid():N}"[..(prefijo.Length + 13)];

    public static Task<HttpResponseMessage> Registrar(string username, string password) =>
        Http.PostAsJsonAsync("api/auth/register", new { username, password });

    public static Task<HttpResponseMessage> Login(string username, string password) =>
        Http.PostAsJsonAsync("api/auth/login", new { username, password });

    /// <summary>Registra un usuario nuevo e inicia sesión; devuelve el token.</summary>
    public static async Task<string> UsuarioConToken(string prefijo = "u")
    {
        var username = UsuarioUnico(prefijo);
        var reg = await Registrar(username, PasswordValido);
        Assert.Equal(HttpStatusCode.Created, reg.StatusCode);
        return await TokenDe(username, PasswordValido);
    }

    public static async Task<string> TokenDe(string username, string password)
    {
        var resp = await Login(username, password);
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        var token = (await Json(resp)).GetProperty("token").GetString();
        Assert.False(string.IsNullOrWhiteSpace(token), "El token viene vacío");
        return token!;
    }

    public static Task<HttpResponseMessage> CrearTarea(string? token, object cuerpo) =>
        Enviar(HttpMethod.Post, "api/tasks", token, cuerpo);

    public static Task<HttpResponseMessage> ListarTareas(string? token) =>
        Enviar(HttpMethod.Get, "api/tasks", token);

    public static Task<HttpResponseMessage> CompletarTarea(string? token, long id) =>
        Enviar(HttpMethod.Patch, $"api/tasks/{id}/complete", token);

    public static async Task<long> CrearTareaOk(string token, string titulo)
    {
        var resp = await CrearTarea(token, new { title = titulo, description = "creada por las pruebas de aceptación" });
        Assert.Equal(HttpStatusCode.Created, resp.StatusCode);
        return (await Json(resp)).GetProperty("id").GetInt64();
    }

    public static async Task<HttpResponseMessage> Enviar(HttpMethod metodo, string ruta, string? token, object? cuerpo = null)
    {
        using var req = new HttpRequestMessage(metodo, ruta);
        if (token is not null) req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        if (cuerpo is not null) req.Content = JsonContent.Create(cuerpo);
        return await Http.SendAsync(req);
    }

    public static async Task<JsonElement> Json(HttpResponseMessage resp)
    {
        var texto = await resp.Content.ReadAsStringAsync();
        return JsonDocument.Parse(texto).RootElement.Clone();
    }

    /// <summary>Tareas del usuario autenticado como lista de elementos JSON.</summary>
    public static async Task<List<JsonElement>> Tareas(string token)
    {
        var resp = await ListarTareas(token);
        Assert.Equal(HttpStatusCode.OK, resp.StatusCode);
        var json = await Json(resp);
        Assert.Equal(JsonValueKind.Array, json.ValueKind);
        return json.EnumerateArray().ToList();
    }
}
