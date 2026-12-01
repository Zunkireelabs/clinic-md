import React from 'react';
import Icon from '../../AppIcon';

// Moved verbatim out of BookingActionModal.jsx (CMD-216 split). `ctx` is the modal's scope.
const AssignTab = ({ ctx }) => {
  const { actionError, booking, chairs, dentistSearch, dentists, isAssignmentBlocked, isDentistOptional, isLocked, isTerminal, notes, selectedChair, selectedChairObj, selectedDentists, setDentistSearch, setNotes, setSelectedChair, setSelectedDentists } = ctx;
  return (
              <div className="space-y-4 sm:space-y-6">
                {isAssignmentBlocked && (
                  <div className={`flex items-center space-x-2 px-3 py-2.5 rounded-spa ${isLocked ? 'bg-amber-50 border border-amber-200' : 'bg-gray-50 border border-gray-200'}`}>
                    <Icon name="Lock" size={16} className={isLocked ? 'text-amber-600' : 'text-gray-500'} />
                    <span className={`font-body font-body-medium text-xs ${isLocked ? 'text-amber-700' : 'text-gray-600'}`}>
                      Assignment is disabled — {isLocked ? 'day is closed' : isTerminal ? 'booking is immutable' : 'booking has started'}
                    </span>
                  </div>
                )}

                {/* Section 1: Dentist */}
                <div className="space-y-3">
                  <h3 className="font-heading font-heading-medium text-sm sm:text-base text-text-primary">
                    Dentist
                  </h3>
                  {isDentistOptional && (
                    <p className="font-caption font-caption-normal text-xs text-text-secondary">
                      Optional for {selectedChairObj?.name} — self-service chair, no dentist required.
                    </p>
                  )}
                  {dentists.length === 0 ? (
                    <p className="font-body font-body-normal text-sm text-text-secondary">No dentists available.</p>
                  ) : (
                    <div>
                      <div className="relative mb-2">
                        <Icon name="Search" size={14} className="absolute left-3 top-1/2 -translate-y-1/2 text-text-secondary" />
                        <input
                          type="text"
                          value={dentistSearch}
                          onChange={(e) => setDentistSearch(e.target.value)}
                          placeholder="Search dentists..."
                          className="w-full pl-8 pr-3 py-2 bg-background border border-border rounded-spa text-sm focus:outline-hidden focus:ring-1 focus:ring-primary focus:border-primary"
                        />
                      </div>
                    <div className="space-y-2 max-h-[200px] overflow-y-auto">
                      {dentists
                        .filter(t => !dentistSearch.trim() || t.name.toLowerCase().includes(dentistSearch.toLowerCase()))
                        .map((dentist) => {
                        const isSelected = selectedDentists.includes(dentist.id);
                        const isCurrentlyAssigned = booking?.dentists?.some(t => t.id === dentist.id)
                          || booking?.dentist?.id === dentist.id;
                        return (
                          <label
                            key={dentist.id}
                            className={`flex items-center space-x-3 sm:space-x-4 p-3 rounded-spa border-2 spa-transition-fast min-h-[52px] ${
                              isAssignmentBlocked ? 'cursor-not-allowed opacity-60' : 'cursor-pointer'
                            } ${
                              isSelected
                                ? 'border-primary bg-primary/5' : 'border-border hover:border-primary/50'
                            }`}
                          >
                            <input
                              type="checkbox"
                              value={dentist.id}
                              checked={isSelected}
                              disabled={isAssignmentBlocked}
                              onChange={(e) => {
                                if (e.target.checked) {
                                  setSelectedDentists(prev => [...prev, dentist.id]);
                                } else {
                                  setSelectedDentists(prev => prev.filter(id => id !== dentist.id));
                                }
                              }}
                              className="text-primary focus:ring-primary w-4 h-4 rounded-sm disabled:cursor-not-allowed"
                            />
                            <div className="flex-1 min-w-0">
                              <div className="flex items-center justify-between gap-2">
                                <span className="font-body font-body-medium text-sm text-text-primary truncate">
                                  {dentist.name}
                                  {isCurrentlyAssigned && (
                                    <span className="ml-2 inline-flex items-center px-1.5 py-0.5 rounded-sm text-[10px] font-bold uppercase bg-success/10 text-success">Assigned</span>
                                  )}
                                </span>
                                <span className="text-xs font-caption font-caption-normal text-text-secondary capitalize shrink-0">
                                  {dentist.gender}
                                </span>
                              </div>
                              {dentist.specialties && dentist.specialties.length > 0 && (
                                <div className="flex flex-wrap gap-1 mt-1">
                                  {dentist.specialties.map((specialty) => (
                                    <span
                                      key={specialty}
                                      className="inline-flex items-center px-2 py-0.5 rounded-sm text-xs font-caption font-caption-normal bg-accent/10 text-accent"
                                    >
                                      {specialty}
                                    </span>
                                  ))}
                                </div>
                              )}
                            </div>
                          </label>
                        );
                      })}
                    </div>
                    </div>
                  )}
                </div>

                {/* Section 2: Chair */}
                {chairs.length > 0 && (
                  <div className="space-y-3">
                    <h3 className="font-heading font-heading-medium text-sm sm:text-base text-text-primary">
                      Chair
                    </h3>
                    <div className="space-y-2 max-h-[200px] overflow-y-auto">
                      {/* Unassign chair option */}
                      <label
                        className={`flex items-center space-x-3 sm:space-x-4 p-3 rounded-spa border-2 spa-transition-fast min-h-touch ${
                          isAssignmentBlocked ? 'cursor-not-allowed opacity-60' : 'cursor-pointer'
                        } ${
                          selectedChair === ''
                            ? 'border-primary bg-primary/5' : 'border-border hover:border-primary/50'
                        }`}
                      >
                        <input
                          type="radio"
                          name="chair"
                          value=""
                          checked={selectedChair === ''}
                          disabled={isAssignmentBlocked}
                          onChange={() => setSelectedChair('')}
                          className="text-primary focus:ring-primary w-4 h-4 disabled:cursor-not-allowed"
                        />
                        <span className="font-body font-body-normal text-sm text-text-secondary italic">No chair assigned</span>
                      </label>
                      {chairs.map((chair) => (
                        <label
                          key={chair.id}
                          className={`flex items-center space-x-3 sm:space-x-4 p-3 rounded-spa border-2 spa-transition-fast min-h-touch ${
                            isAssignmentBlocked ? 'cursor-not-allowed opacity-60' : 'cursor-pointer'
                          } ${
                            selectedChair === chair.id
                              ? 'border-primary bg-primary/5' : 'border-border hover:border-primary/50'
                          }`}
                        >
                          <input
                            type="radio"
                            name="chair"
                            value={chair.id}
                            checked={selectedChair === chair.id}
                            disabled={isAssignmentBlocked}
                            onChange={(e) => setSelectedChair(e.target.value)}
                            className="text-primary focus:ring-primary w-4 h-4 disabled:cursor-not-allowed"
                          />
                          <div className="flex items-center gap-2">
                            <Icon name="DoorOpen" size={14} className="text-text-secondary" />
                            <span className="font-body font-body-medium text-sm text-text-primary">
                              {chair.name}
                              {booking?.chairId === chair.id && (
                                <span className="ml-2 inline-flex items-center px-1.5 py-0.5 rounded-sm text-[10px] font-bold uppercase bg-primary/10 text-primary">Allocated</span>
                              )}
                            </span>
                          </div>
                        </label>
                      ))}
                    </div>
                  </div>
                )}

                <div className="space-y-1.5 sm:space-y-2">
                  <label className="inline-block font-body font-body-medium text-xs sm:text-sm text-text-primary">
                    Assignment Notes
                  </label>
                  <textarea
                    value={notes}
                    onChange={(e) => setNotes(e.target.value)}
                    placeholder="Add any special instructions for the dentist..."
                    rows={3}
                    disabled={isAssignmentBlocked}
                    className="w-full px-3 py-2.5 border border-border rounded-spa bg-surface text-text-primary text-sm focus:ring-2 focus:ring-primary focus:border-primary spa-transition-fast resize-none disabled:opacity-60 disabled:cursor-not-allowed"
                  />
                </div>

                {actionError && (
                  <div className="flex items-center space-x-2 px-3 py-2.5 rounded-spa bg-error/10 border border-error/20">
                    <Icon name="AlertTriangle" size={14} className="text-error shrink-0" />
                    <span className="font-body font-body-normal text-xs text-error">{actionError}</span>
                  </div>
                )}
              </div>
  );
};

export default AssignTab;
