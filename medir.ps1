<#
.SYNOPSIS
  Mide una versión (V1 o V2) con el mismo procedimiento: analizador estático, pruebas de aceptación y cobertura.

.DESCRIPTION
  1. Exporta el último commit del repositorio de la versión a una carpeta temporal (no toca el repo).
  2. Analizador: agrega SonarAnalyzer.CSharp (versión fija) y los analizadores .NET en modo Recommended
     mediante un Directory.Build.props temporal, compila y resume los hallazgos por severidad.
  3. Vacía la base de datos de la versión (DROP/CREATE).
  4. Inicia la API bajo dotnet-coverage, ejecuta AT01–AT15 y la preparación de AT16,
     reinicia la API y ejecuta AT16. Combina la cobertura de ambas ejecuciones.
  5. Escribe todo en resultados\<Version>_<fecha>\ y un resumen.md.

.EXAMPLE
  .\medir.ps1 -Version V1 -Repo C:\enrykez\github.com\tareas-v1-vibecoding -Proyecto TareasV1.Api\TareasV1.Api.csproj -BaseDatos tareas_v1 -UsuarioBD tareas_v1
#>
param(
    [Parameter(Mandatory)][ValidateSet('V1','V2','REF')][string]$Version,
    [Parameter(Mandatory)][string]$Repo,
    [Parameter(Mandatory)][string]$Proyecto,
    [string]$BaseDatos,
    [string]$UsuarioBD,
    [string]$Url = 'http://localhost:5080',
    [switch]$SinBD   # sólo para probar el script sin MySQL: omite el vaciado de la base y AT04 fallará
)

$ErrorActionPreference = 'Continue'   # los comandos nativos escriben en stderr; los errores se validan con throw
$SonarVersion = '10.37.0.15768'
$Mysql = 'C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe'
$Aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$Pruebas = Join-Path $Aqui 'Aceptacion.Tests\Aceptacion.Tests.csproj'
$Sello = Get-Date -Format 'yyyyMMdd_HHmmss'
$Salida = Join-Path $Aqui "resultados\${Version}_$Sello"
New-Item -ItemType Directory -Force -Path $Salida | Out-Null
$Log = Join-Path $Salida 'medicion.log'
function Anotar([string]$m) { $l = "[{0:HH:mm:ss}] {1}" -f (Get-Date), $m; Write-Host $l; Add-Content -Path $Log -Value $l -Encoding UTF8 }

# ---------- 0. Datos del entorno ----------
$commit = (git -C $Repo rev-parse HEAD).Trim()
$remoto = (git -C $Repo remote get-url origin 2>$null)
Anotar "Versión $Version, repo $Repo, commit $commit"
@(
  "Version: $Version", "Repositorio: $remoto", "Commit: $commit", "Fecha: $(Get-Date -Format s)",
  "SDK .NET: $(dotnet --version)", "SonarAnalyzer.CSharp: $SonarVersion", "dotnet-coverage: $((dotnet-coverage --version) -join ' ')",
  "SO: $([Environment]::OSVersion.VersionString)"
) | Set-Content -Path (Join-Path $Salida 'entorno.txt') -Encoding UTF8

# ---------- 1. Copias limpias del commit ----------
function Exportar([string]$destino) {
    if (Test-Path $destino) { Remove-Item -Recurse -Force $destino }
    New-Item -ItemType Directory -Path $destino | Out-Null
    $zip = "$destino.zip"
    git -C $Repo archive --format=zip -o $zip HEAD
    Expand-Archive -Path $zip -DestinationPath $destino -Force
    Remove-Item $zip
}
$TmpBase = Join-Path $env:TEMP "vibecoding_$Version"
$CopiaAnalisis = "${TmpBase}_analisis"
$CopiaEjecucion = "${TmpBase}_ejecucion"
Exportar $CopiaAnalisis
Exportar $CopiaEjecucion

# ---------- 2. Analizador estático ----------
Anotar 'Analizador: compilando con SonarAnalyzer.CSharp y analizadores .NET (Recommended)'
# El archivo se inyecta con CustomBeforeMicrosoftCommonProps para no pisar el Directory.Build.props de la versión.
# AnalysisMode y TreatWarningsAsErrors van como propiedades globales para que el proyecto no pueda cambiarlas.
$dirSarif = Join-Path $Salida 'sarif'
New-Item -ItemType Directory -Force -Path $dirSarif | Out-Null
$propsAnalisis = Join-Path $Salida 'analisis.props'
@"
<Project>
  <PropertyGroup>
    <ErrorLog>$dirSarif\`$(MSBuildProjectName).sarif,version=2.1</ErrorLog>
  </PropertyGroup>
  <ItemGroup>
    <PackageReference Include="SonarAnalyzer.CSharp" Version="$SonarVersion" PrivateAssets="all" Condition="'`$(ManagePackageVersionsCentrally)' != 'true'" />
    <PackageReference Include="SonarAnalyzer.CSharp" VersionOverride="$SonarVersion" PrivateAssets="all" Condition="'`$(ManagePackageVersionsCentrally)' == 'true'" />
  </ItemGroup>
</Project>
"@ | Set-Content -Path $propsAnalisis -Encoding UTF8
dotnet build (Join-Path $CopiaAnalisis $Proyecto) --no-incremental "-p:CustomBeforeMicrosoftCommonProps=$propsAnalisis" `
    -p:AnalysisMode=Recommended -p:TreatWarningsAsErrors=false -p:EnforceCodeStyleInBuild=false *> (Join-Path $Salida 'analisis_build.txt')
if ($LASTEXITCODE -ne 0) { throw 'La compilación para el análisis falló; ver analisis_build.txt' }

$filas = @(); $vistos = @{}; $suprimidos = 0
foreach ($sarif in Get-ChildItem -Path $dirSarif -Filter *.sarif) {
$doc = Get-Content -Raw -Path $sarif.FullName -Encoding UTF8 | ConvertFrom-Json
foreach ($run in $doc.runs) {
    $reglas = @{}
    foreach ($r in $run.tool.driver.rules) { $reglas[$r.id] = $r }
    foreach ($res in $run.results) {
        if ($res.suppressions) { $suprimidos++; continue }
        $ubic = ''
        if ($res.locations) {
            $pl = $res.locations[0].physicalLocation
            $ubic = '{0}:{1}' -f ($pl.artifactLocation.uri -replace '.*?/(?=[^/]+/[^/]+$)', ''), $pl.region.startLine
        }
        $clave = "$($res.ruleId)|$ubic"
        if ($vistos.ContainsKey($clave)) { continue }; $vistos[$clave] = 1
        $cat = ''
        if ($reglas.ContainsKey($res.ruleId) -and $reglas[$res.ruleId].properties) { $cat = $reglas[$res.ruleId].properties.category }
        # Correspondencia de severidades (ver README):
        #   Sonar Blocker/Critical o regla .NET de categoría Security -> Alta
        #   Sonar Major -> Media;  Sonar Minor/Info y demás reglas .NET -> Baja
        if ($res.ruleId -like 'S*') {
            if ($cat -match '^(Blocker|Critical)') { $sev = 'Alta' } elseif ($cat -match '^Major') { $sev = 'Media' } else { $sev = 'Baja' }
        } else {
            if ($cat -eq 'Security') { $sev = 'Alta' } else { $sev = 'Baja' }
        }
        $msg = $res.message.text
        $filas += [pscustomobject]@{ Severidad = $sev; Regla = $res.ruleId; Categoria = $cat; Ubicacion = $ubic; Mensaje = $msg }
    }
}
}
$filas | Sort-Object Severidad, Regla | Export-Csv -Path (Join-Path $Salida 'analisis_hallazgos.csv') -NoTypeInformation -Encoding UTF8
$alta = @($filas | Where-Object Severidad -eq 'Alta').Count
$media = @($filas | Where-Object Severidad -eq 'Media').Count
$baja = @($filas | Where-Object Severidad -eq 'Baja').Count
$porRegla = $filas | Group-Object Severidad, Regla, Categoria | Sort-Object Name | ForEach-Object { "| $($_.Name -replace ', ', ' | ') | $($_.Count) |" }
Anotar "Analizador: altos $alta, medios $media, bajos $baja"

# ---------- 3. Base de datos limpia ----------
$cadena = $null
if (-not $SinBD) {
    $seguro = Read-Host "Contraseña de MySQL para el usuario $UsuarioBD" -AsSecureString
    $plano = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($seguro))
    $env:MYSQL_PWD = $plano
    & $Mysql -u $UsuarioBD -h localhost -e "DROP DATABASE IF EXISTS ``$BaseDatos``; CREATE DATABASE ``$BaseDatos``;"
    Remove-Item Env:\MYSQL_PWD
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo vaciar la base de datos' }
    $cadena = "Server=localhost;Database=$BaseDatos;User ID=$UsuarioBD;Password=$plano"
    Anotar "Base $BaseDatos vaciada"
}

# ---------- 4. Ejecución bajo cobertura y pruebas ----------
dotnet build (Join-Path $CopiaEjecucion $Proyecto) -c Debug *> (Join-Path $Salida 'build_ejecucion.txt')
if ($LASTEXITCODE -ne 0) { throw 'La versión no compila; ver build_ejecucion.txt' }
dotnet build $Pruebas *> $null
$dirProyecto = Split-Path -Parent (Join-Path $CopiaEjecucion $Proyecto)

function Iniciar-Api([string]$sesion, [string]$archivo) {
    $env:ASPNETCORE_ENVIRONMENT = 'Development'   # igual para ambas versiones (carga user-secrets)
    $argumentos = "collect --session-id $sesion -f cobertura -o `"$archivo`" `"dotnet run --no-build --project \`"$dirProyecto\`"`""
    $p = Start-Process -FilePath 'dotnet-coverage' -ArgumentList $argumentos -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput (Join-Path $Salida "api_$sesion.out.txt") -RedirectStandardError (Join-Path $Salida "api_$sesion.err.txt")
    for ($i = 0; $i -lt 90; $i++) {
        try { Invoke-WebRequest -Uri "$Url/api/tasks" -UseBasicParsing -TimeoutSec 2 | Out-Null; return $p }
        catch { if ($_.Exception.Response) { return $p } }   # cualquier respuesta HTTP (p. ej. 401) indica que ya escucha
        Start-Sleep -Seconds 1
    }
    throw "La API no respondió en $Url; ver api_$sesion.*.txt"
}
function Detener-Api([string]$sesion, $proceso) {
    dotnet-coverage shutdown $sesion *> $null
    $proceso.WaitForExit(30000) | Out-Null
    Get-Process -Name ($Proyecto -replace '.*\\', '' -replace '\.csproj$', '') -ErrorAction SilentlyContinue | Stop-Process -Force
}
function Probar([string]$filtro, [string]$nombre) {
    $env:ACEPTACION_URL = $Url
    if ($cadena) { $env:ACEPTACION_DB = $cadena }
    dotnet test $Pruebas --no-build --filter $filtro --logger "trx;LogFileName=$nombre.trx" --results-directory $Salida *> (Join-Path $Salida "$nombre.txt")
}

$s1 = "v_$Sello" + '_a'; $s2 = "v_$Sello" + '_b'
$cov1 = Join-Path $Salida 'cobertura_1.xml'; $cov2 = Join-Path $Salida 'cobertura_2.xml'
Anotar 'Iniciando la API (fase 1)'
$p1 = Iniciar-Api $s1 $cov1
Probar 'Fase=Principal' 'pruebas_AT01-AT15'
Probar 'Fase=Preparacion' 'preparacion_AT16'
Detener-Api $s1 $p1
Anotar 'Reiniciando la API (fase 2)'
$p2 = Iniciar-Api $s2 $cov2
Probar 'Fase=PostReinicio' 'pruebas_AT16'
Detener-Api $s2 $p2
$env:ACEPTACION_DB = $null

$covFinal = Join-Path $Salida 'cobertura.xml'
dotnet-coverage merge -f cobertura -o $covFinal $cov1 $cov2 *> $null

# ---------- 5. Resumen ----------
function Contar-Trx([string]$nombre) {
    $ruta = Join-Path $Salida "$nombre.trx"
    if (-not (Test-Path $ruta)) { return @{ ok = 0; total = 0; fallidas = @('(sin resultados)') } }
    [xml]$t = Get-Content -Raw -Path $ruta -Encoding UTF8
    $r = $t.TestRun.Results.UnitTestResult
    @{ ok = @($r | Where-Object outcome -eq 'Passed').Count; total = @($r).Count
       fallidas = @($r | Where-Object outcome -ne 'Passed' | ForEach-Object testName) }
}
$a = Contar-Trx 'pruebas_AT01-AT15'; $b = Contar-Trx 'pruebas_AT16'; $prep = Contar-Trx 'preparacion_AT16'
$aprobadas = $a.ok + $b.ok
[xml]$cx = Get-Content -Raw -Path $covFinal -Encoding UTF8
# Cobertura de todos los ensamblados de la aplicación (prefijo del proyecto, p. ej. TareasV2.*), excluidas las pruebas.
$prefijo = (($Proyecto -replace '.*\', '') -split '\.')[0]
$paquetes = @($cx.coverage.packages.package | Where-Object { $_.name -like "$prefijo*" -and $_.name -notmatch 'Test' })
$lv = 0; $lc = 0; $bv = 0; $bc = 0
foreach ($pq in $paquetes) {
    foreach ($ln in $pq.SelectNodes('.//class/lines/line')) {
        $lv++; if ([int]$ln.hits -gt 0) { $lc++ }
        if ($ln.'condition-coverage' -match '\((\d+)/(\d+)\)') { $bc += [int]$Matches[1]; $bv += [int]$Matches[2] }
    }
}
$ensamblado = ($paquetes | ForEach-Object name) -join ', '
if ($lv) { $lineas = [math]::Round(100.0 * $lc / $lv, 1) } else { $lineas = 'n/d' }
if ($bv) { $ramas = [math]::Round(100.0 * $bc / $bv, 1) } else { $ramas = 'n/d' }

$fallidas = @($a.fallidas + $b.fallidas) | Where-Object { $_ }
$resumen = @"
# Resultados de medición: $Version

- Repositorio: $remoto
- Commit medido: ``$commit``
- Fecha: $(Get-Date -Format 'yyyy-MM-dd HH:mm')

| Métrica | Valor |
|---|---|
| Pruebas de aceptación aprobadas | $aprobadas / 16 |
| Cobertura de líneas ($ensamblado) | $lineas % ($lc de $lv) |
| Cobertura de ramas | $ramas % |
| Hallazgos del analizador (altos / medios / bajos) | $alta / $media / $baja |
| Hallazgos suprimidos en el código (no contados) | $suprimidos |

Preparación de AT16 (no cuenta): $($prep.ok)/$($prep.total) aprobada.

## Pruebas no aprobadas
$(if ($fallidas.Count) { ($fallidas | ForEach-Object { "- $_" }) -join "`n" } else { '- Ninguna' })

## Hallazgos por regla
| Severidad | Regla | Categoría | Cantidad |
|---|---|---|---|
$($porRegla -join "`n")

Detalle: ``analisis_hallazgos.csv``, ``pruebas_*.txt``/``.trx``, ``cobertura.xml``.
"@
$resumen | Set-Content -Path (Join-Path $Salida 'resumen.md') -Encoding UTF8
Anotar "Listo. Resumen en $Salida\resumen.md"
Write-Host ''
Write-Host $resumen
