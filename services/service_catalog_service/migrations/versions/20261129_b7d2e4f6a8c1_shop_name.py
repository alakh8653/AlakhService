"""the shop's name on each service, for search results

Revision ID: b7d2e4f6a8c1
Revises: 8a1f3c5e7b92
Create Date: 2026-11-29 00:00:00

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = 'b7d2e4f6a8c1'
down_revision: Union[str, Sequence[str], None] = '8a1f3c5e7b92'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    # Filled in for existing services by shop_service's regular listing sync.
    op.add_column('service_listings', sa.Column('shop_name', sa.String(length=200), nullable=True))


def downgrade() -> None:
    op.drop_column('service_listings', 'shop_name')
