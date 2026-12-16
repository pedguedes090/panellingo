from __future__ import annotations

import asyncio
import json
from collections.abc import AsyncIterator
from typing import Any

Message = dict[str, Any]


class EventBus:
    """In-process fan-out for server-sent events (segment edits, new translations)."""

    def __init__(self, keepalive: float = 20.0, max_queue: int = 64) -> None:
        self._subscribers: set[asyncio.Queue[Message]] = set()
        self._keepalive = keepalive
        self._max_queue = max_queue

    @property
    def subscribers(self) -> int:
        return len(self._subscribers)

    def subscribe(self) -> asyncio.Queue[Message]:
        queue: asyncio.Queue[Message] = asyncio.Queue(maxsize=self._max_queue)
        self._subscribers.add(queue)
        return queue

    def unsubscribe(self, queue: asyncio.Queue[Message]) -> None:
        self._subscribers.discard(queue)

    def publish(self, event: str, payload: dict[str, Any]) -> None:
        message: Message = {"event": event, "data": payload}
        for queue in list(self._subscribers):
            try:
                queue.put_nowait(message)
            except asyncio.QueueFull:  # a stalled client must not block the rest
                self._subscribers.discard(queue)

    async def stream(self) -> AsyncIterator[Message]:
        queue = self.subscribe()
        try:
            while True:
                try:
                    yield await asyncio.wait_for(queue.get(), timeout=self._keepalive)
                except asyncio.TimeoutError:
                    yield {"event": "ping", "data": {}}
        finally:
            self.unsubscribe(queue)

    @staticmethod
    def format(message: Message) -> str:
        payload = json.dumps(message["data"], ensure_ascii=False)
        return f"event: {message['event']}\ndata: {payload}\n\n"


bus = EventBus()
