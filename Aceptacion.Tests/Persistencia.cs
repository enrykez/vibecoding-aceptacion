using System.Net;
using Aceptacion.Tests.Soporte;

namespace Aceptacion.Tests;

// AT16 exige reiniciar la aplicación, por eso se ejecuta en dos fases:
//   1) dotnet test --filter "Fase=Preparacion"   (no cuenta en el resultado: sólo siembra datos)
//   2) reiniciar la API
//   3) dotnet test --filter "Fase=PostReinicio"  (AT16, sí cuenta)
// El script medir.ps1 hace estos pasos.

public class Persistencia
{
    private const string Usuario = "persist_at16";
    private const string Titulo = "Tarea persistente AT16";

    [Fact(DisplayName = "PREP AT16 Sembrar usuario y tarea antes del reinicio")]
    [Trait("Fase", "Preparacion")]
    public async Task Preparar()
    {
        var reg = await Api.Registrar(Usuario, Api.PasswordValido);
        Assert.True(reg.StatusCode is HttpStatusCode.Created or HttpStatusCode.Conflict, $"Registro devolvió {(int)reg.StatusCode}");
        var token = await Api.TokenDe(Usuario, Api.PasswordValido);
        await Api.CrearTareaOk(token, Titulo);
    }

    [Fact(DisplayName = "AT16 Tras reiniciar la aplicación el usuario y sus tareas siguen existiendo")]
    [Trait("Fase", "PostReinicio")]
    public async Task AT16()
    {
        var token = await Api.TokenDe(Usuario, Api.PasswordValido);
        var titulos = (await Api.Tareas(token)).Select(t => t.GetProperty("title").GetString()).ToList();
        Assert.Contains(Titulo, titulos);
    }
}
