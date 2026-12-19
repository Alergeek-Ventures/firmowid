// Shows the hook's element, a drop area over the page, while a file is dragged over the page;
// dragged text or links pass through to the fields underneath.
// The listeners on the body go with the element, as a page may render it only at times.
export const FileUploadDragNDrop = {
    mounted() {
        const dropArea = this.el;
        let hideDropAreaTimeout = null;

        const showDropArea = () => {
            dropArea.classList.remove("hidden");
            dropArea.classList.add("flex", "opacity-100");
        };

        const hideDropArea = () => {
            setTimeout(() => {
                dropArea.classList.add("hidden");
                dropArea.classList.remove("flex");
            }, 160);
            dropArea.classList.remove("opacity-100");
        };

        this.handleDragover = (e) => {
            if (!e.dataTransfer?.types.includes("Files")) return;
            e.preventDefault();
            e.stopPropagation();
            showDropArea();
            clearTimeout(hideDropAreaTimeout);
            hideDropAreaTimeout = setTimeout(hideDropArea, 200);
        };

        dropArea.addEventListener("dragover", this.handleDragover);
        dropArea.addEventListener("dragenter", this.handleDragover);

        document.body.addEventListener("dragover", this.handleDragover);
        document.body.addEventListener("dragenter", this.handleDragover);
    },

    destroyed() {
        document.body.removeEventListener("dragover", this.handleDragover);
        document.body.removeEventListener("dragenter", this.handleDragover);
    }
};
