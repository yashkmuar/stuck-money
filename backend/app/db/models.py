from datetime import datetime

from sqlalchemy import Boolean, SmallInteger, Text, func
from sqlalchemy.dialects.postgresql import ARRAY, ENUM, TIMESTAMP
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


class Base(DeclarativeBase):
    pass


# Already created by db/sql/002_types.sql; SQLAlchemy must only reference it.
asset_type_enum = ENUM("epf", name="asset_type", schema="app", create_type=False)


class RejectionReason(Base):
    __tablename__ = "rejection_reasons"
    __table_args__ = {"schema": "app"}

    code: Mapped[str] = mapped_column(Text, primary_key=True)
    asset_type: Mapped[str] = mapped_column(asset_type_enum, nullable=False, default="epf")
    label_en: Mapped[str] = mapped_column(Text, nullable=False)
    label_hi: Mapped[str | None] = mapped_column(Text)
    patterns: Mapped[list[str]] = mapped_column(ARRAY(Text), nullable=False, default=list)
    severity: Mapped[int] = mapped_column(SmallInteger, nullable=False, default=3)
    remediation_summary: Mapped[str | None] = mapped_column(Text)
    active: Mapped[bool] = mapped_column(Boolean, nullable=False, default=True)
    created_at: Mapped[datetime] = mapped_column(TIMESTAMP(timezone=True), server_default=func.now())
    updated_at: Mapped[datetime] = mapped_column(TIMESTAMP(timezone=True), server_default=func.now())
