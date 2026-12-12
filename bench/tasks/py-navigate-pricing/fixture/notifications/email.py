"""Notifications: email."""
from dataclasses import dataclass
from typing import Dict, List


@dataclass
class Export:
    id: str
    name: str
    active: bool = True

_EXPORTS: Dict[str, Export] = {}


def rename_export(item_id: str, name: str = "") -> Export:
    """Rename a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def count_export(item_id: str, name: str = "") -> Export:
    """Count a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def create_export(item_id: str, name: str = "") -> Export:
    """Create a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def archive_export(item_id: str, name: str = "") -> Export:
    """Archive a export."""
    item = _EXPORTS.get(item_id) or Export(id=item_id, name=name or item_id)
    _EXPORTS[item_id] = item
    return item

def all_exports() -> List[Export]:
    return sorted(_EXPORTS.values(), key=lambda i: i.name)


@dataclass
class Domain:
    id: str
    name: str
    active: bool = True

_DOMAINS: Dict[str, Domain] = {}


def transfer_domain(item_id: str, name: str = "") -> Domain:
    """Transfer a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def list_domain(item_id: str, name: str = "") -> Domain:
    """List a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def count_domain(item_id: str, name: str = "") -> Domain:
    """Count a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def create_domain(item_id: str, name: str = "") -> Domain:
    """Create a domain."""
    item = _DOMAINS.get(item_id) or Domain(id=item_id, name=name or item_id)
    _DOMAINS[item_id] = item
    return item

def all_domains() -> List[Domain]:
    return sorted(_DOMAINS.values(), key=lambda i: i.name)


@dataclass
class Webhook:
    id: str
    name: str
    active: bool = True

_WEBHOOKS: Dict[str, Webhook] = {}


def create_webhook(item_id: str, name: str = "") -> Webhook:
    """Create a webhook."""
    item = _WEBHOOKS.get(item_id) or Webhook(id=item_id, name=name or item_id)
    _WEBHOOKS[item_id] = item
    return item

def list_webhook(item_id: str, name: str = "") -> Webhook:
    """List a webhook."""
    item = _WEBHOOKS.get(item_id) or Webhook(id=item_id, name=name or item_id)
    _WEBHOOKS[item_id] = item
    return item

def count_webhook(item_id: str, name: str = "") -> Webhook:
    """Count a webhook."""
    item = _WEBHOOKS.get(item_id) or Webhook(id=item_id, name=name or item_id)
    _WEBHOOKS[item_id] = item
    return item

def archive_webhook(item_id: str, name: str = "") -> Webhook:
    """Archive a webhook."""
    item = _WEBHOOKS.get(item_id) or Webhook(id=item_id, name=name or item_id)
    _WEBHOOKS[item_id] = item
    return item

def all_webhooks() -> List[Webhook]:
    return sorted(_WEBHOOKS.values(), key=lambda i: i.name)

