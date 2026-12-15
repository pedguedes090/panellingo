import asyncio

import pytest

from panellingo.core.events import EventBus


def test_publish_reaches_every_subscriber() -> None:
    bus = EventBus()
    first = bus.subscribe()
    second = bus.subscribe()
    assert bus.subscribers == 2

    bus.publish("segment", {"segment_id": 7})

    assert first.get_nowait()["data"]["segment_id"] == 7
    assert second.get_nowait()["event"] == "segment"


def test_unsubscribe_stops_delivery() -> None:
    bus = EventBus()
    queue = bus.subscribe()
    bus.unsubscribe(queue)
    bus.publish("segment", {})
    assert queue.empty()


def test_slow_subscriber_is_dropped_instead_of_blocking() -> None:
    bus = EventBus(max_queue=2)
    queue = bus.subscribe()
    for index in range(5):
        bus.publish("spam", {"i": index})
    assert bus.subscribers == 0
    assert queue.qsize() == 2


def test_format_is_valid_sse() -> None:
    text = EventBus.format({"event": "segment", "data": {"translation": "Chào"}})
    assert text == 'event: segment\ndata: {"translation": "Chào"}\n\n'


@pytest.mark.anyio
async def test_stream_yields_events_then_keepalive() -> None:
    bus = EventBus(keepalive=0.01)
    stream = bus.stream()
    pending = asyncio.create_task(stream.__anext__())
    await asyncio.sleep(0)
    bus.publish("segment", {"segment_id": 1})
    assert (await pending)["data"]["segment_id"] == 1
    assert bus.subscribers == 1

    assert (await stream.__anext__())["event"] == "ping"
    await stream.aclose()
    assert bus.subscribers == 0
