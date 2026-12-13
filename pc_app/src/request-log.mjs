import { MAX_REQUEST_LOGS } from "./constants.mjs";

export class RequestLog {
  #entries = [];
  #onChange;

  constructor({ onChange = null } = {}) {
    this.#onChange = typeof onChange === "function" ? onChange : null;
  }

  add(type, detail = {}) {
    const entry = {
      time: new Date().toISOString(),
      type,
      ...detail
    };
    this.#entries.unshift(entry);
    this.#entries = this.#entries.slice(0, MAX_REQUEST_LOGS);
    if (this.#onChange) {
      try {
        this.#onChange(entry);
      } catch {
        // Ignore observer errors.
      }
    }
  }

  list() {
    return [...this.#entries];
  }
}
