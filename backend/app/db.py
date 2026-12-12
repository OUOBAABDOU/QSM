from collections.abc import Iterator
from typing import Annotated

from fastapi import Depends, Request
from sqlalchemy import Engine, create_engine
from sqlalchemy.orm import Session

from app.config import database_url


def make_engine(url: str | None = None) -> Engine:
    return create_engine(database_url(url), pool_pre_ping=True)


def get_db(request: Request) -> Iterator[Session]:
    # Les écritures sont validées par la route avant le renvoi de sa réponse.
    # Une exception laisse Session.close() annuler la transaction restante.
    with Session(request.app.state.engine, expire_on_commit=False) as session:
        yield session


Db = Annotated[Session, Depends(get_db)]
