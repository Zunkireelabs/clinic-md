import React from 'react';
import Button from '../Button';
import CustomSelect from '../CustomSelect';
import Icon from '../../AppIcon';
import BlockOverlapWarning from '../BlockOverlapWarning';

// Moved verbatim out of BookingActionModal.jsx (CMD-216 split). `ctx` is the modal's scope.
const ExtendAndNewBookingPanels = ({ ctx }) => {
  const { booking, chairs, dentists, extendError, extendOptions, extendPanelRef, extendSubmitting, format12h, handleExtendTreatment, handleNewBookingSubmit, inputClasses, newBookingBlockMsg, newBookingError, newBookingForm, newBookingMode, newBookingPanelRef, newBookingSubmitting, rebookLabel, setNewBookingForm, setNewBookingMode, setShowExtendPanel, showExtendPanel, timeOptions, treatments, variant } = ctx;
  return (
    <>
            {/* Extend Treatment — longer-duration variant panel */}
            {showExtendPanel && (
              <div ref={extendPanelRef} className="space-y-4 scroll-mt-4">
                <div className="flex items-center justify-between">
                  <div className="flex items-center gap-2">
                    <Icon name="Clock" size={18} className="text-primary" />
                    <h3 className="font-heading font-heading-medium text-sm sm:text-base text-text-primary">
                      Extend Treatment
                    </h3>
                  </div>
                  <button
                    onClick={() => setShowExtendPanel(false)}
                    className="p-1.5 rounded-spa hover:bg-background spa-transition-fast text-text-secondary hover:text-text-primary"
                  >
                    <Icon name="X" size={16} />
                  </button>
                </div>

                {extendError && (
                  <div className="flex items-center gap-2 px-3 py-2 rounded-spa bg-error/10 border border-error/20">
                    <Icon name="AlertCircle" size={14} className="text-error shrink-0" />
                    <span className="font-body text-xs text-error">{extendError}</span>
                  </div>
                )}

                <div className="space-y-2">
                  {extendOptions.map(option => (
                    <button
                      key={option.id}
                      onClick={() => handleExtendTreatment(option)}
                      disabled={extendSubmitting}
                      className="w-full flex items-center justify-between px-3 py-2.5 rounded-spa border border-border hover:border-primary/50 hover:bg-primary/5 spa-transition-fast text-left disabled:opacity-50"
                    >
                      <span className="font-body font-body-medium text-sm text-text-primary">
                        {option.name} — {option.duration_minutes}min
                      </span>
                      <span className="font-data text-sm text-primary">NPR {option.price_npr}</span>
                    </button>
                  ))}
                </div>
              </div>
            )}

            {/* Add Another Treatment / Rebook Form */}
            {!showExtendPanel && newBookingMode && (
              <div ref={newBookingPanelRef} className="space-y-4 scroll-mt-4">
                <div className="flex items-center justify-between">
                  <div className="flex items-center gap-2">
                    <Icon name={newBookingMode === 'rebook' ? 'CalendarClock' : 'PlusCircle'} size={18} className="text-primary" />
                    <h3 className="font-heading font-heading-medium text-sm sm:text-base text-text-primary">
                      {newBookingMode === 'rebook' ? `${rebookLabel} Treatment` : 'Add Another Treatment'}
                    </h3>
                  </div>
                  <button
                    onClick={() => setNewBookingMode(null)}
                    className="p-1.5 rounded-spa hover:bg-background spa-transition-fast text-text-secondary hover:text-text-primary"
                  >
                    <Icon name="X" size={16} />
                  </button>
                </div>

                <div className="bg-background/50 rounded-spa p-3 border border-border/50">
                  <p className="font-body text-xs text-text-secondary">
                    Customer: <span className="font-semibold text-text-primary">{booking.customerName}</span>
                    {booking.customerPhone && <span className="ml-2">({booking.customerPhone})</span>}
                  </p>
                  {newBookingMode === 'rebook' && (
                    <p className="font-body text-xs text-text-secondary mt-1">
                      Same treatment: <span className="font-semibold text-text-primary">{booking.treatment}</span>
                    </p>
                  )}
                </div>

                {newBookingError && (
                  <div className="flex items-center gap-2 px-3 py-2 rounded-spa bg-error/10 border border-error/20">
                    <Icon name="AlertCircle" size={14} className="text-error shrink-0" />
                    <span className="font-body text-xs text-error">{newBookingError}</span>
                  </div>
                )}

                <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                  {/* Treatment — editable only for "add another treatment" */}
                  {newBookingMode === 'add-treatment' && (
                    <div className="sm:col-span-2">
                      <label className="inline-block font-body font-body-medium text-xs text-text-secondary mb-1">Treatment *</label>
                      <CustomSelect
                        value={newBookingForm.treatmentId}
                        onChange={(val) => setNewBookingForm(f => ({ ...f, treatmentId: val }))}
                        options={treatments.map(s => ({ value: s.id, label: `${s.name} — ${s.duration_minutes}min — NPR ${s.price_npr}` }))}
                        placeholder="Select treatment..."
                        searchable
                        size="sm"
                      />
                    </div>
                  )}

                  {/* Date */}
                  <div>
                    <label className="inline-block font-body font-body-medium text-xs text-text-secondary mb-1">Date *</label>
                    <input
                      type="date"
                      value={newBookingForm.date}
                      min={new Date().toISOString().slice(0, 10)}
                      onChange={e => setNewBookingForm(f => ({ ...f, date: e.target.value }))}
                      className={inputClasses}
                    />
                  </div>

                  {/* Time */}
                  <div>
                    <label className="inline-block font-body font-body-medium text-xs text-text-secondary mb-1">Time *</label>
                    <CustomSelect
                      value={newBookingForm.startTime}
                      onChange={(val) => setNewBookingForm(f => ({ ...f, startTime: val }))}
                      options={timeOptions.map(t => ({ value: t, label: format12h(t) }))}
                      placeholder="Select time..."
                      searchable
                      size="sm"
                    />
                  </div>

                  {/* Dentist */}
                  <div>
                    <label className="inline-block font-body font-body-medium text-xs text-text-secondary mb-1">Dentist</label>
                    <CustomSelect
                      value={newBookingForm.dentistId}
                      onChange={(val) => setNewBookingForm(f => ({ ...f, dentistId: val }))}
                      options={[{ value: '', label: 'Any available' }, ...dentists.map(t => ({ value: t.id, label: t.name }))]}
                      placeholder="Any available"
                      size="sm"
                    />
                  </div>

                  {/* Chair */}
                  <div>
                    <label className="inline-block font-body font-body-medium text-xs text-text-secondary mb-1">Chair</label>
                    <CustomSelect
                      value={newBookingForm.chairId}
                      onChange={(val) => setNewBookingForm(f => ({ ...f, chairId: val }))}
                      options={[{ value: '', label: 'Any available' }, ...chairs.map(r => ({ value: r.id, label: r.name }))]}
                      placeholder="Any available"
                      size="sm"
                    />
                  </div>
                </div>

                <BlockOverlapWarning message={newBookingBlockMsg} />

                <div className="flex items-center justify-end gap-2 pt-2">
                  <Button variant="outline" onClick={() => setNewBookingMode(null)} className="min-h-touch sm:min-h-0">
                    Cancel
                  </Button>
                  <Button
                    variant="primary"
                    onClick={handleNewBookingSubmit}
                    loading={newBookingSubmitting}
                    disabled={!!newBookingBlockMsg}
                    className="min-h-touch sm:min-h-0"
                  >
                    {newBookingMode === 'rebook' ? rebookLabel : 'Create Booking'}
                  </Button>
                </div>
              </div>
            )}
    </>
  );
};

export default ExtendAndNewBookingPanels;
