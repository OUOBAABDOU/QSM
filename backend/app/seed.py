from argparse import ArgumentParser
from getpass import getpass

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.auth import passwords
from app.db import make_engine
from app.models import CashRegister, Location, Store, User


def provision_user(db: Session, login: str, password: str, display_name: str, role: str) -> User:
    login, display_name = login.strip().lower(), display_name.strip()
    if not (1 <= len(login) <= 64 and 1 <= len(display_name) <= 120):
        raise ValueError("Saisir un identifiant et un nom valides.")
    if not 12 <= len(password) <= 256:
        raise ValueError("Le mot de passe doit contenir entre 12 et 256 caractères.")
    if role not in {"OWNER", "CASHIER", "STOCK_KEEPER"}:
        raise ValueError("Rôle invalide.")
    if db.scalar(select(User.id).where(User.login == login)) is not None:
        raise ValueError("Cet identifiant existe déjà.")
    store = db.scalar(select(Store).where(Store.code == "QSM"))
    if store is None:
        store = Store(code="QSM", name="Magasin pilote QSM")
        db.add(store)
        db.flush()
        location = Location(store_id=store.id, code="MAG-01", name="Magasin principal")
        db.add(location)
        db.flush()
        db.add(CashRegister(location_id=location.id, name="Caisse principale"))
    user = User(
        store_id=store.id, login=login, display_name=display_name,
        password_hash=passwords.hash(password), role=role,
    )
    db.add(user)
    db.flush()
    return user


def main() -> None:
    parser = ArgumentParser(description="Créer un compte dans la base du pilote QSM.")
    parser.add_argument("login")
    parser.add_argument("--name", default="Propriétaire QSM")
    parser.add_argument("--role", choices=["OWNER", "CASHIER", "STOCK_KEEPER"], default="OWNER")
    args = parser.parse_args()
    password = getpass("Mot de passe du compte QSM : ")
    if getpass("Confirmer le mot de passe : ") != password:
        parser.error("Les mots de passe diffèrent.")
    engine = make_engine()
    try:
        with Session(engine) as db, db.begin():
            provision_user(db, args.login, password, args.name, args.role)
    except ValueError as error:
        parser.error(str(error))
    finally:
        engine.dispose()
    print("Compte de vente QSM créé.")


if __name__ == "__main__":
    main()
