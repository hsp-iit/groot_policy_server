#!/usr/bin/env python
"""Patched launcher for lerobot's async_inference PolicyServer.

Monkeypatches PolicyServer._predict_action_chunk so the postprocessor runs
ONCE on the whole (B, chunk_size, action_dim) action tensor instead of
looping over chunk steps and calling it per single action. GR00T N1.7's
native relative-action decode step requires whole-chunk decoding for
"RTC, async policy server"; the stock per-action loop raises
NotImplementedError on every inference call for GR00T N1.7 checkpoints
(e.g. PANDA-HSP/groot17-panda-ee-put_coffee_panda_ee).

This patches lerobot at runtime instead of editing its installed files, so a
stock `pip install lerobot[async,groot]==0.6.1` is all that is needed.

Usage (same CLI as `python -m lerobot.async_inference.policy_server`):
    python run_policy_server_patched.py --host=0.0.0.0 --port=8080 --fps=10
"""

import gc
import time
from concurrent import futures
from dataclasses import asdict
from pprint import pformat

import draccus
import grpc
import torch

from lerobot.async_inference.configs import PolicyServerConfig
from lerobot.async_inference.policy_server import PolicyServer, raw_observation_to_observation
from lerobot.transport import services_pb2_grpc


def _predict_action_chunk_patched(self, observation_t):
    start_prepare = time.perf_counter()
    observation = raw_observation_to_observation(
        observation_t.get_observation(),
        self.lerobot_features,
        self.policy_image_features,
    )
    prepare_time = time.perf_counter() - start_prepare

    start_preprocess = time.perf_counter()
    observation = self.preprocessor(observation)
    self.last_processed_obs = observation_t
    preprocessing_time = time.perf_counter() - start_preprocess

    start_inference = time.perf_counter()
    action_tensor = self._get_action_chunk(observation)
    inference_time = time.perf_counter() - start_inference
    self.logger.info(
        f"Preprocessing and inference took {inference_time:.4f}s, action shape: {action_tensor.shape}"
    )

    # Patched: postprocessor gets the whole (B, chunk_size, action_dim) chunk
    # in one call (required by GR00T N1.7's relative-action decode step),
    # not one (B, action_dim) slice at a time.
    start_postprocess = time.perf_counter()
    action_tensor = self.postprocessor(action_tensor)
    action_tensor = action_tensor.detach().cpu().squeeze(0)
    self.logger.debug(f"Postprocessed action shape: {action_tensor.shape}")

    action_chunk = self._time_action_chunk(
        observation_t.get_timestamp(), list(action_tensor), observation_t.get_timestep()
    )
    postprocess_stops = time.perf_counter()
    postprocessing_time = postprocess_stops - start_postprocess

    self.logger.info(
        f"Observation {observation_t.get_timestep()} | "
        f"Total time: {1000 * (postprocess_stops - start_prepare):.2f}ms"
    )
    self.logger.debug(
        f"Observation {observation_t.get_timestep()} | "
        f"Prepare time: {1000 * prepare_time:.2f}ms | "
        f"Preprocessing time: {1000 * preprocessing_time:.2f}ms | "
        f"Inference time: {1000 * inference_time:.2f}ms | "
        f"Postprocessing time: {1000 * postprocessing_time:.2f}ms | "
        f"Total time: {1000 * (postprocess_stops - start_prepare):.2f}ms"
    )
    return action_chunk


PolicyServer._predict_action_chunk = _predict_action_chunk_patched


_orig_send_policy_instructions = PolicyServer.SendPolicyInstructions


def _send_policy_instructions_patched(self, request, context):
    """Drop the previous checkpoint before loading the next one.

    Stock SendPolicyInstructions runs on every client connection and does
    `self.policy = policy_class.from_pretrained(...)`. The new model is fully
    built before that assignment rebinds the name, so the old one is still
    referenced throughout the load: the process needs room for BOTH at once.
    GR00T N1.7 is ~12 GB of fp32 weights, so the second client run of the day
    wants ~24 GB and dies with "CUDA out of memory" on any 24 GB card. On the
    46 GB L40S this merely wasted memory and nobody noticed.

    Releasing first costs one extra reload per reconnect (~15 s from page
    cache) and makes the server survive any number of client runs -- including
    runs that switch to a different checkpoint, which is when this bites
    hardest.
    """
    if getattr(self, "policy", None) is not None:
        self.policy = None
        self.preprocessor = None
        self.postprocessor = None
        gc.collect()
        if torch.cuda.is_available():
            torch.cuda.empty_cache()
        self.logger.info("Previous policy released before loading the next one")
    return _orig_send_policy_instructions(self, request, context)


PolicyServer.SendPolicyInstructions = _send_policy_instructions_patched


@draccus.wrap()
def serve(cfg: PolicyServerConfig):
    logging_cfg = pformat(asdict(cfg))
    print(logging_cfg)

    policy_server = PolicyServer(cfg)

    server = grpc.server(futures.ThreadPoolExecutor(max_workers=4))
    services_pb2_grpc.add_AsyncInferenceServicer_to_server(policy_server, server)
    server.add_insecure_port(f"{cfg.host}:{cfg.port}")

    policy_server.logger.info(f"PolicyServer (patched) started on {cfg.host}:{cfg.port}")
    server.start()
    server.wait_for_termination()
    policy_server.logger.info("Server terminated")


if __name__ == "__main__":
    serve()
