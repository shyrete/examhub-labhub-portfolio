#!/usr/bin/env bash
# M7-02-Maintenance-UpdateManager.sh - TFE EU ExamHub - M7 - Azure Update Manager (serveurs Arc)
# Shyrete Neziri - 10/12/2026 - v3 (teste OK le 10/12 a 11:52) - a lancer dans Azure Cloud Shell (Bash, connexion MFA)
# Tout passe par l'API ARM (az rest) : l'extension CLI 'maintenance' 1.2.1 n'a pas
# les options de correctifs et renvoie 'Bad Request' pour les serveurs Arc.
# 1. Cree/met a jour la configuration mc-examhub-correctifs
# 2. Affecte EXWEB01 et EXWEB02   3. Controles
# Relancable. Ne supprime rien, sauf --supprimer (nettoyage 17/12). Aucun secret dans ce fichier.
set -euo pipefail

RG="rg-eubs-tfe"
REGION="italynorth"                       # seule region autorisee ou Arc existe
MC_NOM="mc-examhub-correctifs"
SERVEURS=("EXWEB01" "EXWEB02")            # 2 serveurs seulement (cout ~5 $US/serveur/mois)
DEBUT="2026-12-13 03:00"
DUREE="02:00"
RECURRENCE="Week Sunday"
FUSEAU="Romance Standard Time"            # nom Windows du fuseau Bruxelles/Paris
API="2023-04-01"

az config set extension.use_dynamic_install=yes_without_prompt --only-show-errors >/dev/null
SUB=$(az account show --query id -o tsv)
ARM="https://management.azure.com"
MC_ID="/subscriptions/$SUB/resourceGroups/$RG/providers/Microsoft.Maintenance/maintenanceConfigurations/$MC_NOM"

srv_id()   { echo "/subscriptions/$SUB/resourceGroups/$RG/providers/Microsoft.HybridCompute/machines/$1"; }
affect_url() { echo "$ARM$(srv_id "$1")/providers/Microsoft.Maintenance/configurationAssignments/${1}-correctifs?api-version=$API"; }

# --- Nettoyage (17/12) -------------------------------------------------------
if [[ "${1:-}" == "--supprimer" ]]; then
  echo "ATTENTION : suppression des affectations et de la configuration $MC_NOM."
  read -r -p "Taper OUI pour confirmer : " rep
  [[ "$rep" == "OUI" ]] || { echo "Annule."; exit 0; }
  for srv in "${SERVEURS[@]}"; do
    az rest --method delete --url "$(affect_url "$srv")" -o none \
      && echo "   $srv : affectation supprimee" || echo "   $srv : pas d'affectation"
  done
  az rest --method delete --url "$ARM$MC_ID?api-version=$API" -o none && echo "   $MC_NOM supprimee"
  exit 0
fi

echo "0. Abonnement : $(az account show --query name -o tsv)  |  groupe : $RG  |  region : $REGION"

# --- 1. Configuration de maintenance -----------------------------------------
echo "1. Configuration de maintenance $MC_NOM (API ARM $API)"
BODY=$(cat <<JSON
{
  "location": "$REGION",
  "tags": { "Projet": "TFE" },
  "properties": {
    "maintenanceScope": "InGuestPatch",
    "visibility": "Custom",
    "extensionProperties": { "InGuestPatchMode": "User" },
    "maintenanceWindow": {
      "startDateTime": "$DEBUT",
      "duration": "$DUREE",
      "timeZone": "$FUSEAU",
      "recurEvery": "$RECURRENCE",
      "expirationDateTime": "9999-12-31 23:59:59"
    },
    "installPatches": {
      "rebootSetting": "IfRequired",
      "windowsParameters": { "classificationsToInclude": ["Critical", "Security"] }
    }
  }
}
JSON
)
az rest --method put --url "$ARM$MC_ID?api-version=$API" --body "$BODY" --query name -o tsv | sed 's/^/   creee : /'

# --- 2. Affectation des serveurs Arc -----------------------------------------
echo "2. Affectation des serveurs Arc"
for srv in "${SERVEURS[@]}"; do
  statut=$(az connectedmachine show -g "$RG" -n "$srv" --query status -o tsv 2>/dev/null || echo "introuvable")
  if [[ "$statut" != "Connected" ]]; then
    echo "   $srv : agent Arc '$statut' -> ignore (verifier azcmagent show)"
    continue
  fi
  az rest --method put --url "$(affect_url "$srv")" \
    --body "{\"location\": \"$REGION\", \"properties\": {\"maintenanceConfigurationId\": \"$MC_ID\", \"resourceId\": \"$(srv_id "$srv")\"}}" \
    -o none
  echo "   $srv : affecte a $MC_NOM"
done

# --- 3. Controles ------------------------------------------------------------
echo
echo "3. Controles"
az rest --method get --url "$ARM$MC_ID?api-version=$API" \
  --query "{Nom:name, Region:location, Debut:properties.maintenanceWindow.startDateTime, Duree:properties.maintenanceWindow.duration, Recurrence:properties.maintenanceWindow.recurEvery, Fuseau:properties.maintenanceWindow.timeZone, Redemarrage:properties.installPatches.rebootSetting, Classes:join(', ', properties.installPatches.windowsParameters.classificationsToInclude)}" \
  -o table
echo
for srv in "${SERVEURS[@]}"; do
  az rest --method get \
    --url "$ARM$(srv_id "$srv")/providers/Microsoft.Maintenance/configurationAssignments?api-version=$API" \
    --query "value[].{Serveur:'$srv', Affectation:name}" -o tsv
done
echo
echo "Premiere fenetre : dimanche $DEBUT (Bruxelles). Aucun correctif n'est installe maintenant."
echo "Nettoyage le 17/12 : bash $(basename "$0") --supprimer"
