from datetime import datetime
from decimal import Decimal
from uuid import UUID, uuid4

from sqlalchemy import (
    BigInteger,
    CheckConstraint,
    DateTime,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    Numeric,
    String,
    UniqueConstraint,
    func,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


class Base(DeclarativeBase):
    pass


class Identified:
    id: Mapped[UUID] = mapped_column(primary_key=True, default=uuid4)


class Store(Identified, Base):
    __tablename__ = "stores"
    code: Mapped[str] = mapped_column(String(32), unique=True)
    name: Mapped[str] = mapped_column(String(120))
    sync_position: Mapped[int] = mapped_column(BigInteger, server_default="0")


class StoreConfiguration(Base):
    __tablename__ = "store_configurations"
    __table_args__ = (
        CheckConstraint("language IN ('fr','en')", name="ck_store_language"),
    )
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"), primary_key=True)
    activity_profile: Mapped[str] = mapped_column(String(32))
    language: Mapped[str] = mapped_column(String(2))
    currency: Mapped[str] = mapped_column(String(3))


class InterfacePreference(Base):
    __tablename__ = "interface_preferences"
    __table_args__ = (
        CheckConstraint("mode IN ('simplified','advanced')", name="ck_interface_mode"),
    )
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"), primary_key=True)
    mode: Mapped[str] = mapped_column(String(12))


class Location(Identified, Base):
    __tablename__ = "locations"
    __table_args__ = (
        UniqueConstraint("store_id", "code"),
        CheckConstraint("location_type IN ('STORE','WAREHOUSE')", name="ck_location_type"),
    )
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    code: Mapped[str] = mapped_column(String(32))
    name: Mapped[str] = mapped_column(String(120))
    location_type: Mapped[str] = mapped_column(String(12), server_default="STORE")


class User(Identified, Base):
    __tablename__ = "users"
    __table_args__ = (CheckConstraint("role IN ('OWNER','CASHIER','STOCK_KEEPER')", name="ck_user_role"),)
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    login: Mapped[str] = mapped_column(String(64), unique=True)
    display_name: Mapped[str] = mapped_column(String(120))
    password_hash: Mapped[str] = mapped_column(String(255))
    role: Mapped[str] = mapped_column(String(24))
    active: Mapped[bool] = mapped_column(server_default=text("true"))


class AuthSession(Base):
    __tablename__ = "auth_sessions"
    token_hash: Mapped[str] = mapped_column(String(64), primary_key=True)
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"), index=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True)


class AuthAttemptLimit(Base):
    __tablename__ = "auth_attempt_limits"
    key: Mapped[str] = mapped_column(String(64), primary_key=True)
    attempts: Mapped[int]
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), index=True)


class StoreDevice(Base):
    __tablename__ = "store_devices"
    id: Mapped[UUID] = mapped_column(primary_key=True)
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    name: Mapped[str] = mapped_column(String(120))
    paired_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class DevicePairingCode(Base):
    __tablename__ = "device_pairing_codes"
    digest: Mapped[str] = mapped_column(String(64), primary_key=True)
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    device_id: Mapped[UUID | None] = mapped_column(ForeignKey("store_devices.id"))
    claimed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class DeviceSyncAccess(Base):
    __tablename__ = "device_sync_access"
    device_id: Mapped[UUID] = mapped_column(ForeignKey("store_devices.id"), primary_key=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    expires_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))


class OfflineRegister(Base):
    __tablename__ = "offline_registers"
    device_id: Mapped[UUID] = mapped_column(ForeignKey("store_devices.id"), primary_key=True)
    register_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    name: Mapped[str] = mapped_column(String(120))
    location_id: Mapped[UUID | None] = mapped_column(ForeignKey("locations.id"))
    active: Mapped[bool] = mapped_column(server_default=text("true"))


class OfflineStockQuota(Base):
    __tablename__ = "offline_stock_quotas"
    __table_args__ = (
        ForeignKeyConstraint(["device_id", "register_id"], ["offline_registers.device_id", "offline_registers.register_id"]),
        CheckConstraint("granted_qty > 0 AND used_qty >= 0 AND used_qty <= granted_qty", name="ck_offline_stock_quota"),
        Index("ix_offline_stock_quota_stock", "location_id", "product_id"),
    )
    device_id: Mapped[UUID] = mapped_column(primary_key=True)
    register_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    location_id: Mapped[UUID] = mapped_column(ForeignKey("locations.id"), primary_key=True)
    product_id: Mapped[UUID] = mapped_column(ForeignKey("products.id"), primary_key=True)
    granted_qty: Mapped[Decimal] = mapped_column(Numeric(18, 6))
    used_qty: Mapped[Decimal] = mapped_column(Numeric(18, 6), server_default="0")


class StoreSyncConflict(Identified, Base):
    __tablename__ = "store_sync_conflicts"
    __table_args__ = (
        CheckConstraint("direction IN ('OUTGOING','INCOMING')", name="ck_sync_conflict_direction"),
        CheckConstraint("decision IN ('RETRY','RESOLVED')", name="ck_sync_conflict_decision"),
        Index("ix_sync_conflict_store_date", "store_id", "reported_at"),
    )
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    device_id: Mapped[UUID] = mapped_column(ForeignKey("store_devices.id"))
    operation_id: Mapped[UUID]
    direction: Mapped[str] = mapped_column(String(8))
    reference: Mapped[str] = mapped_column(String(240))
    author: Mapped[str] = mapped_column(String(120))
    reason: Mapped[str] = mapped_column(String(800))
    evidence: Mapped[dict] = mapped_column(JSONB)
    retryable: Mapped[bool]
    reported_by: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    reported_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    decision: Mapped[str | None] = mapped_column(String(8))
    decision_note: Mapped[str | None] = mapped_column(String(800))
    decided_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    decided_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Product(Identified, Base):
    __tablename__ = "products"
    __table_args__ = (
        UniqueConstraint("store_id", "sku"),
        CheckConstraint("retail_minor >= 0", name="ck_product_price"),
    )
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    sku: Mapped[str] = mapped_column(String(64))
    name: Mapped[str] = mapped_column(String(160))
    stock_unit: Mapped[str] = mapped_column(String(32))
    retail_minor: Mapped[int] = mapped_column(BigInteger)
    active: Mapped[bool] = mapped_column(server_default=text("true"))


class ProductCode(Identified, Base):
    __tablename__ = "product_codes"
    __table_args__ = (
        UniqueConstraint("store_id", "code"),
        CheckConstraint("stock_factor > 0", name="ck_product_code_factor"),
    )
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    product_id: Mapped[UUID] = mapped_column(ForeignKey("products.id"), index=True)
    code: Mapped[str] = mapped_column(String(128))
    unit: Mapped[str] = mapped_column(String(32))
    stock_factor: Mapped[Decimal] = mapped_column(Numeric(18, 6))


class CashRegister(Identified, Base):
    __tablename__ = "cash_registers"
    __table_args__ = (UniqueConstraint("location_id", "name"),)
    location_id: Mapped[UUID] = mapped_column(ForeignKey("locations.id"))
    name: Mapped[str] = mapped_column(String(120))


class CashSession(Identified, Base):
    __tablename__ = "cash_sessions"
    __table_args__ = (
        Index("uq_open_cash_session", "register_id", unique=True, postgresql_where=text("closed_at IS NULL")),
        CheckConstraint("opening_minor >= 0", name="ck_cash_opening"),
        CheckConstraint(
            "(closed_at IS NULL AND closed_by IS NULL AND counted_minor IS NULL AND expected_minor IS NULL)"
            " OR (closed_at IS NOT NULL AND closed_by IS NOT NULL AND counted_minor IS NOT NULL"
            " AND counted_minor >= 0 AND expected_minor IS NOT NULL AND expected_minor >= 0)",
            name="ck_cash_closure",
        ),
    )
    register_id: Mapped[UUID] = mapped_column(ForeignKey("cash_registers.id"), index=True)
    opening_minor: Mapped[int] = mapped_column(BigInteger)
    opened_by: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    opened_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    closed_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    closed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    counted_minor: Mapped[int | None] = mapped_column(BigInteger)
    expected_minor: Mapped[int | None] = mapped_column(BigInteger)


class Sale(Identified, Base):
    __tablename__ = "sales"
    __table_args__ = (
        CheckConstraint("status IN ('DRAFT','CONFIRMED')", name="ck_sale_status"),
        CheckConstraint("total_minor >= 0 AND version >= 1", name="ck_sale_version_total"),
        CheckConstraint(
            "(status = 'CONFIRMED') = (confirmed_at IS NOT NULL AND confirmed_by IS NOT NULL)",
            name="ck_sale_confirmation",
        ),
    )
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"), index=True)
    location_id: Mapped[UUID] = mapped_column(ForeignKey("locations.id"))
    cash_session_id: Mapped[UUID] = mapped_column(ForeignKey("cash_sessions.id"), index=True)
    created_by: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    status: Mapped[str] = mapped_column(String(16), server_default="DRAFT")
    version: Mapped[int] = mapped_column(server_default="1")
    total_minor: Mapped[int] = mapped_column(BigInteger, server_default="0")
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    confirmed_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    confirmed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class SaleLine(Identified, Base):
    __tablename__ = "sale_lines"
    __table_args__ = (
        UniqueConstraint("sale_id", "position"),
        CheckConstraint("quantity > 0 AND stock_factor > 0 AND stock_qty > 0", name="ck_sale_line_quantity"),
        CheckConstraint("unit_price_minor >= 0 AND line_total_minor >= 0", name="ck_sale_line_amounts"),
    )
    sale_id: Mapped[UUID] = mapped_column(ForeignKey("sales.id"), index=True)
    position: Mapped[int]
    product_id: Mapped[UUID] = mapped_column(ForeignKey("products.id"))
    product_code: Mapped[str | None] = mapped_column(String(128))
    sku: Mapped[str] = mapped_column(String(64))
    product_name: Mapped[str] = mapped_column(String(160))
    unit: Mapped[str] = mapped_column(String(32))
    quantity: Mapped[Decimal] = mapped_column(Numeric(18, 6))
    stock_factor: Mapped[Decimal] = mapped_column(Numeric(18, 6))
    stock_qty: Mapped[Decimal] = mapped_column(Numeric(18, 6))
    unit_price_minor: Mapped[int] = mapped_column(BigInteger)
    line_total_minor: Mapped[int] = mapped_column(BigInteger)


class Payment(Identified, Base):
    __tablename__ = "payments"
    __table_args__ = (CheckConstraint("amount_minor > 0 AND received_minor >= amount_minor", name="ck_payment_amount"),)
    sale_id: Mapped[UUID] = mapped_column(ForeignKey("sales.id"), unique=True)
    method: Mapped[str] = mapped_column(String(16))
    amount_minor: Mapped[int] = mapped_column(BigInteger)
    received_minor: Mapped[int] = mapped_column(BigInteger)
    recorded_by: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    recorded_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class StockBalance(Base):
    __tablename__ = "stock_balances"
    __table_args__ = (CheckConstraint("on_hand_qty >= 0", name="ck_nonnegative_stock"),)
    location_id: Mapped[UUID] = mapped_column(ForeignKey("locations.id"), primary_key=True)
    product_id: Mapped[UUID] = mapped_column(ForeignKey("products.id"), primary_key=True)
    on_hand_qty: Mapped[Decimal] = mapped_column(Numeric(18, 6), server_default="0")


class StockOperation(Identified, Base):
    __tablename__ = "stock_operations"
    __table_args__ = (
        Index("uq_stock_sale_operation", "sale_id", unique=True, postgresql_where=text("kind = 'SALE'")),
        CheckConstraint("kind IN ('OPENING','ADJUSTMENT','RECEIPT','SALE','SYNC_SALE','SYNC_TRANSFER')", name="ck_stock_operation_kind"),
        CheckConstraint("(kind = 'SALE') = (sale_id IS NOT NULL)", name="ck_stock_operation_sale"),
    )
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    kind: Mapped[str] = mapped_column(String(16))
    sale_id: Mapped[UUID | None] = mapped_column(ForeignKey("sales.id"))
    actor_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    reason: Mapped[str] = mapped_column(String(240))
    posted_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class StockMovement(Identified, Base):
    __tablename__ = "stock_movements"
    __table_args__ = (
        Index("ix_stock_movement_balance", "location_id", "product_id"),
        CheckConstraint("delta_qty <> 0", name="ck_stock_movement_delta"),
    )
    operation_id: Mapped[UUID] = mapped_column(ForeignKey("stock_operations.id"), index=True)
    location_id: Mapped[UUID] = mapped_column(ForeignKey("locations.id"))
    product_id: Mapped[UUID] = mapped_column(ForeignKey("products.id"))
    sale_line_id: Mapped[UUID | None] = mapped_column(ForeignKey("sale_lines.id"), unique=True)
    delta_qty: Mapped[Decimal] = mapped_column(Numeric(18, 6))


class IdempotencyKey(Base):
    __tablename__ = "idempotency_keys"
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"), primary_key=True)
    operation: Mapped[str] = mapped_column(String(32), primary_key=True)
    request_key: Mapped[UUID] = mapped_column(primary_key=True)
    request_hash: Mapped[str] = mapped_column(String(64))
    actor_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    result: Mapped[dict | None] = mapped_column(JSONB(none_as_null=True))
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class AuditEvent(Identified, Base):
    __tablename__ = "audit_events"
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    action: Mapped[str] = mapped_column(String(64))
    actor_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    entity_id: Mapped[UUID] = mapped_column(index=True)
    occurred_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    details: Mapped[dict] = mapped_column(JSONB)


class OutboxEvent(Identified, Base):
    __tablename__ = "outbox_events"
    __table_args__ = (UniqueConstraint("store_id", "store_position", name="uq_outbox_store_position"),)
    store_id: Mapped[UUID] = mapped_column(ForeignKey("stores.id"))
    event_type: Mapped[str] = mapped_column(String(64))
    schema_version: Mapped[int] = mapped_column(server_default="1")
    aggregate_id: Mapped[UUID] = mapped_column(index=True)
    occurred_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    payload: Mapped[dict] = mapped_column(JSONB)
    published_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    store_position: Mapped[int | None] = mapped_column(BigInteger)

