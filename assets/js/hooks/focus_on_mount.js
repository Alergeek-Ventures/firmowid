export const FocusOnMount = {
  mounted() {
    // On phones a focused field would bring up the keyboard and hide the
    // timesheet bar, so the field waits for a tap there.
    if (window.matchMedia("(max-width: 767.98px)").matches) return;
    this.el.focus();

    // `data-caret="end"` puts the caret after the text instead of selecting it.
    if (this.el.dataset.caret === "end") {
      const end = this.el.value.length;
      this.el.setSelectionRange(end, end);
    } else {
      this.el.select();
    }
  },
};
