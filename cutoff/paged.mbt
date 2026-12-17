// Lazily allocated, fixed-size pages for the sparse per-cell columns.
//
// `new_sheet` used to zero dense arrays of n cells before the first edit.
// Values, formulas and texts stay dense (`eval_ast` takes `Array[Value]`, and
// validation #36 records why paging formulas/texts cost more than it saved);
// the dependency indexes are mostly empty, so they are stored as pages of 256
// cells: a fresh sheet allocates only a small page table and pays for a page
// the first time a cell in that page is written. The per-cell sweep stamps are
// packed into `seen` and `root_gen` instead (see engine.mbt): paging them cost
// ~20 ns per per-edge lookup and regressed propagation / 5000-consumer edits
// by 20-43% on bench-gate.

///|
const PAGED_PAGE : Int32 = 256

///|
pub struct Paged[T] {
  pages : Array[Array[T]?]
  default : T
}

///|
fn[T] new_paged(n : Int32, default : T) -> Paged[T] {
  let count = (n + PAGED_PAGE - 1) / PAGED_PAGE
  let pages : Array[Array[T]?] = Array::make(count, None)
  Paged::{ pages, default, }
}

///|
const PAGED_SHIFT : Int32 = 8

///|
#inline
#alias("_[_]")
pub fn[T] Paged::at(self : Paged[T], i : Int32) -> T {
  match self.pages[i >> PAGED_SHIFT] {
    Some(page) => page[i & (PAGED_PAGE - 1)]
    None => self.default
  }
}

///|
#inline
#alias("_[_]=_")
pub fn[T] Paged::set(self : Paged[T], i : Int32, v : T) -> Unit {
  let pi = i >> PAGED_SHIFT
  let off = i & (PAGED_PAGE - 1)
  match self.pages[pi] {
    Some(page) => page[off] = v
    None => {
      let page = Array::make(PAGED_PAGE, self.default)
      page[off] = v
      self.pages[pi] = Some(page)
    }
  }
}
