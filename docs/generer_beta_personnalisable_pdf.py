"""Génère le PDF consolidé de la bêta personnalisable."""
from generer_configuration_metier_pdf import generate

if __name__ == "__main__":
    generate("CAHIER_DES_CHARGES_BETA_QSM_PERSONNALISABLE.md",
             "QSM_Cahier_des_charges_Beta_personnalisable.pdf",
             "Bêta pilote", header="BÊTA PERSONNALISABLE", footer="Version de travail")
