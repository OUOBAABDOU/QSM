$ErrorActionPreference = 'Stop'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
  throw 'Flutter est introuvable. Installez Flutter SDK et ajoutez flutter\bin au PATH.'
}
flutter create --platforms=windows,android --project-name qsm .
if ($LASTEXITCODE -ne 0) { throw 'Échec de génération des plateformes Flutter.' }
flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'Échec de récupération des dépendances.' }
flutter run -d windows
