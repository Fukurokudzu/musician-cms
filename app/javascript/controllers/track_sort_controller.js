import { Controller } from "@hotwired/stimulus"

// Sorts the track rows of the release edit form with native HTML5 drag & drop.
// Moving a row rewrites the nested `pos` fields to 1..N, so the visible order
// and the numbers saved by Rails never drift apart. No extra JS dependency.
export default class extends Controller {
  static targets = ["row", "pos"]

  connect() {
    this.draggedRow = null
  }

  disconnect() {
    this.clearDropHints()
    this.draggedRow = null
  }

  dragStart(event) {
    const row = event.currentTarget.closest("[data-track-sort-target='row']")
    if (!row) return

    this.draggedRow = row

    if (event.dataTransfer) {
      event.dataTransfer.effectAllowed = "move"
      // Firefox only starts a drag when some data is set.
      event.dataTransfer.setData("text/plain", "")
      if (event.dataTransfer.setDragImage) {
        event.dataTransfer.setDragImage(row, 16, 16)
      }
    }

    row.classList.add("track-fields--dragging")
  }

  dragOver(event) {
    if (!this.draggedRow || event.currentTarget === this.draggedRow) return

    event.preventDefault()
    if (event.dataTransfer) event.dataTransfer.dropEffect = "move"

    const after = this.isAfterMidpoint(event, event.currentTarget)
    this.clearDropHints()
    event.currentTarget.classList.add(after ? "track-fields--drop-after" : "track-fields--drop-before")
  }

  drop(event) {
    if (!this.draggedRow) return
    event.preventDefault()

    const target = event.currentTarget
    if (target !== this.draggedRow) {
      if (this.isAfterMidpoint(event, target)) {
        target.after(this.draggedRow)
      } else {
        target.before(this.draggedRow)
      }
      this.renumber()
    }

    this.dragEnd()
  }

  dragEnd() {
    if (this.draggedRow) this.draggedRow.classList.remove("track-fields--dragging")
    this.clearDropHints()
    this.draggedRow = null
  }

  // Typing a number is treated as "move this row to that spot". Listening to
  // `change` (not `input`) avoids jumping around while the value is typed.
  posChanged(event) {
    const input = event.currentTarget
    const row = input.closest("[data-track-sort-target='row']")
    if (!row) return

    const rows = this.rowTargets
    const currentIndex = rows.indexOf(row)
    if (currentIndex < 0) return

    const desired = Number.parseInt(input.value, 10)
    const targetIndex = Number.isFinite(desired)
      ? Math.min(Math.max(desired - 1, 0), rows.length - 1)
      : currentIndex

    if (targetIndex !== currentIndex) {
      const reference = rows[targetIndex]
      if (targetIndex < currentIndex) {
        reference.before(row)
      } else {
        reference.after(row)
      }
    }

    this.renumber()
  }

  // Alt + ArrowUp / ArrowDown on the handle mirrors the mouse drag for
  // keyboard users.
  moveWithKeyboard(event) {
    if (!event.altKey || !["ArrowUp", "ArrowDown"].includes(event.key)) return

    const row = event.currentTarget.closest("[data-track-sort-target='row']")
    if (!row) return

    const sibling = event.key === "ArrowUp" ? row.previousElementSibling : row.nextElementSibling
    if (!sibling || !sibling.matches("[data-track-sort-target='row']")) return

    event.preventDefault()
    if (event.key === "ArrowUp") {
      sibling.before(row)
    } else {
      sibling.after(row)
    }
    this.renumber()
  }

  renumber() {
    this.posTargets.forEach((input, index) => {
      input.value = index + 1
    })
  }

  isAfterMidpoint(event, row) {
    const rect = row.getBoundingClientRect()
    return event.clientY > rect.top + rect.height / 2
  }

  clearDropHints() {
    this.rowTargets.forEach((row) => {
      row.classList.remove("track-fields--drop-before", "track-fields--drop-after")
    })
  }
}
