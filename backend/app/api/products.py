from decimal import ROUND_HALF_UP, Decimal, localcontext
from typing import Annotated

from fastapi import APIRouter, Query
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.api.auth import Actor, StockManager
from app.db import Db
from app.errors import problem
from app.models import Product, ProductCode
from app.schemas import MAX_MINOR, ProductInput, ProductView
from app.services.events import audit


router = APIRouter(prefix="/products", tags=["Catalogue"])


def rounded_minor(amount: Decimal) -> int:
    rounded = int(amount.to_integral_value(rounding=ROUND_HALF_UP))
    if rounded > MAX_MINOR:
        raise problem(422, "AMOUNT_OUT_OF_RANGE", "Le prix ou le total dépasse la capacité de la caisse.")
    return rounded


def product_view(product: Product, code: ProductCode | None = None) -> ProductView:
    factor = code.stock_factor if code else Decimal(1)
    with localcontext() as context:
        context.prec = 48
        price = rounded_minor(product.retail_minor * factor)
    return ProductView(
        id=product.id,
        sku=product.sku,
        name=product.name,
        stock_unit=product.stock_unit,
        retail_minor=product.retail_minor,
        code=code.code if code else None,
        unit=code.unit if code else product.stock_unit,
        stock_factor=factor,
        unit_price_minor=price,
    )


@router.get("", response_model=ProductView)
def find_product(code: Annotated[str, Query(min_length=1, max_length=128)], actor: Actor, db: Db) -> ProductView:
    row = db.execute(
        select(Product, ProductCode)
        .join(ProductCode, ProductCode.product_id == Product.id)
        .where(
            Product.store_id == actor.store_id,
            Product.active.is_(True),
            ProductCode.store_id == actor.store_id,
            ProductCode.code == code.strip(),
        )
    ).one_or_none()
    if row is None:
        raise problem(404, "CODE_NOT_FOUND", "Ce code-barres est inconnu du catalogue en ligne.")
    return product_view(row[0], row[1])


@router.post("", status_code=201, response_model=ProductView)
def add_product(body: ProductInput, actor: StockManager, db: Db) -> ProductView:
    if len({item.code for item in body.codes}) != len(body.codes):
        raise problem(422, "DUPLICATE_PRODUCT_CODE", "Chaque code doit apparaître une seule fois.")
    product = Product(
        store_id=actor.store_id, sku=body.sku, name=body.name,
        stock_unit=body.stock_unit, retail_minor=body.retail_minor,
    )
    db.add(product)
    try:
        db.flush()
        for item in body.codes:
            code = ProductCode(store_id=actor.store_id, product_id=product.id, **item.model_dump())
            product_view(product, code)
            db.add(code)
        audit(db, actor, "product.created", product.id, sku=product.sku)
        result = product_view(product)
        db.commit()
    except IntegrityError as error:
        if getattr(error.orig, "sqlstate", None) != "23505":
            raise
        raise problem(409, "PRODUCT_ALREADY_EXISTS", "Cette référence ou ce code-barres est déjà utilisé.") from error
    return result

