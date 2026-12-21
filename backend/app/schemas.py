from datetime import datetime
from decimal import Decimal
from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, SecretStr, StringConstraints


MAX_QTY = Decimal("999999999999.999999")
MAX_MINOR = 9_000_000_000_000_000
Quantity = Annotated[Decimal, Field(max_digits=18, decimal_places=6, allow_inf_nan=False)]
PositiveQuantity = Annotated[Quantity, Field(gt=0)]
MinorAmount = Annotated[int, Field(strict=True, ge=0, le=MAX_MINOR)]
Code = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=128)]
Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=160)]
Sku = Annotated[str, StringConstraints(strip_whitespace=True, to_upper=True, min_length=1, max_length=64)]
Unit = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=32)]
Login = Annotated[str, StringConstraints(strip_whitespace=True, to_lower=True, min_length=1, max_length=64)]
Version = Annotated[int, Field(strict=True, ge=1, le=2_000_000_000)]


class RequestBody(BaseModel):
    model_config = ConfigDict(extra="forbid")


class LoginInput(RequestBody):
    login: Login
    password: Annotated[SecretStr, Field(min_length=1, max_length=256)]


class AccessToken(BaseModel):
    access_token: str
    token_type: Literal["bearer"] = "bearer"
    expires_at: datetime
    login: str
    display_name: str
    role: str


class RegisterView(BaseModel):
    id: UUID
    name: str
    location_id: UUID
    location_name: str


class CashOpen(RequestBody):
    register_id: UUID
    opening_minor: MinorAmount = 0


class CashClose(RequestBody):
    counted_minor: MinorAmount


class CashSessionView(BaseModel):
    id: UUID
    register_id: UUID
    opening_minor: int
    opened_by: UUID
    opened_at: datetime
    closed_at: datetime | None
    closed_by: UUID | None
    counted_minor: int | None
    expected_minor: int | None
    difference_minor: int | None


class ProductCodeInput(RequestBody):
    code: Code
    unit: Unit
    stock_factor: PositiveQuantity = Decimal(1)


class ProductInput(RequestBody):
    sku: Sku
    name: Name
    stock_unit: Unit
    retail_minor: MinorAmount
    codes: Annotated[list[ProductCodeInput], Field(max_length=12)] = Field(default_factory=list)


class ProductView(BaseModel):
    id: UUID
    sku: str
    name: str
    stock_unit: str
    retail_minor: int
    code: str | None = None
    unit: str
    stock_factor: Decimal
    unit_price_minor: int


class StockAdjustment(RequestBody):
    location_id: UUID
    product_id: UUID
    kind: Literal["OPENING", "ADJUSTMENT", "RECEIPT"]
    quantity: Quantity
    reason: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=240)]


class StockView(BaseModel):
    location_id: UUID
    product_id: UUID
    on_hand_qty: Decimal


class AdjustmentView(StockView):
    operation_id: UUID


class StockLocation(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    code: str
    name: str


class StockLevel(StockView):
    sku: str
    name: str
    stock_unit: str
    location_name: str


class StockPage(BaseModel):
    locations: list[StockLocation]
    items: list[StockLevel]
    has_more: bool


class SaleCreate(RequestBody):
    cash_session_id: UUID


class LineInput(RequestBody):
    product_id: UUID
    code: Code | None = None
    quantity: PositiveQuantity


class SaleLinesInput(RequestBody):
    expected_version: Version
    lines: Annotated[list[LineInput], Field(max_length=100)]


class CashConfirmation(RequestBody):
    expected_version: Version
    received_minor: MinorAmount


class SaleLineView(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    product_id: UUID
    product_code: str | None
    sku: str
    product_name: str
    unit: str
    quantity: Decimal
    stock_qty: Decimal
    unit_price_minor: int
    line_total_minor: int


class SaleView(BaseModel):
    id: UUID
    version: int
    status: str
    total_minor: int
    lines: list[SaleLineView]


class PaymentView(BaseModel):
    id: UUID
    method: str
    amount_minor: int
    received_minor: int
    change_minor: int


class SaleReceipt(SaleView):
    confirmed_by: UUID
    confirmed_at: datetime
    payment: PaymentView
