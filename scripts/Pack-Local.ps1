# Local packages default to 1.0.0-local; CI uses versions from release tags.
param([string]$Version = "1.0.0-local")

dotnet build --configuration Release -p:GeneratePackageOnBuild=false "-p:Version=$Version"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
dotnet pack --configuration Release --no-build "-p:Version=$Version"
exit $LASTEXITCODE
