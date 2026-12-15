class DomainError(Exception):
    pass


class EngineError(DomainError):
    """The OCR/translate engine failed."""


class NotFoundError(DomainError):
    """The requested entity does not exist."""


class ConflictError(DomainError):
    """Optimistic locking rejected the write."""
